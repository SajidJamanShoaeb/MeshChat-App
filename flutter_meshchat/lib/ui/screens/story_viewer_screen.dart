import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme/app_theme.dart';
import '../../models/mesh_models.dart';
import '../../state/app_controller.dart';
import '../widgets/user_avatar.dart';

const List<int> kStoryColors = [
  0xFF0B6E5C,
  0xFF1D4ED8,
  0xFF7C3AED,
  0xFFBE185D,
  0xFFB45309,
  0xFF1E293B,
];

class StoriesStrip extends StatelessWidget {
  final AppController controller;
  const StoriesStrip({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final me = controller.account?.username.toLowerCase() ?? '';
    final allStories = controller.stories.where((s) => !s.isExpired).toList();

    final byAuthor = <String, List<MeshStory>>{};
    for (final s in allStories) {
      byAuthor.putIfAbsent(s.authorUsername.toLowerCase(), () => []).add(s);
    }
    for (final list in byAuthor.values) {
      list.sort((a, b) => a.createdAtMs.compareTo(b.createdAtMs));
    }

    final myStories = byAuthor.remove(me) ?? const <MeshStory>[];
    final peerGroups = byAuthor.entries.toList()
      ..sort((a, b) => b.value.last.createdAtMs.compareTo(a.value.last.createdAtMs));

    return SizedBox(
      height: 98,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        children: [
          _StoryAvatarItem(
            label: myStories.isEmpty ? 'Add Status' : 'My Status',
            displayName: controller.account?.displayName ?? 'Me',
            avatarBase64: controller.account?.avatarBase64 ?? '',
            hasUnseen: myStories.isNotEmpty,
            isAddTile: true,
            onTap: () {
              if (myStories.isEmpty) {
                showCreateStoryDialog(context, controller);
              } else {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => StoryViewerScreen(
                      controller: controller,
                      stories: myStories,
                    ),
                  ),
                );
              }
            },
            onLongPress: () => showCreateStoryDialog(context, controller),
          ),
          ...peerGroups.map((entry) {
            final list = entry.value;
            final latest = list.last;
            final hasUnseen = list.any((s) => !s.viewers.contains(me));
            return _StoryAvatarItem(
              label: latest.authorDisplayName,
              displayName: latest.authorDisplayName,
              avatarBase64: latest.authorAvatarBase64,
              hasUnseen: hasUnseen,
              isSeenRing: !hasUnseen,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => StoryViewerScreen(
                    controller: controller,
                    stories: list,
                  ),
                ),
              ),
            );
          }),
          if (peerGroups.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  'Tap + to post a 24h offline status',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StoryAvatarItem extends StatelessWidget {
  final String label;
  final String displayName;
  final String avatarBase64;
  final bool hasUnseen;
  final bool isSeenRing;
  final bool isAddTile;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _StoryAvatarItem({
    required this.label,
    required this.displayName,
    required this.avatarBase64,
    this.hasUnseen = false,
    this.isSeenRing = false,
    this.isAddTile = false,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ringColor = hasUnseen
        ? AppTheme.meshAccentMint
        : isSeenRing
            ? Colors.grey.shade400
            : theme.colorScheme.outlineVariant;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox(
          width: 68,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                children: [
                  Container(
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: ringColor, width: 2.5),
                    ),
                    child: UserAvatar(
                      displayName: displayName,
                      avatarBase64: avatarBase64,
                      radius: 23,
                    ),
                  ),
                  if (isAddTile)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: CircleAvatar(
                        radius: 10,
                        backgroundColor: theme.colorScheme.primary,
                        child: const Icon(
                          Icons.add,
                          size: 13,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class StoryViewerScreen extends StatefulWidget {
  final AppController controller;
  final List<MeshStory> stories;

  const StoryViewerScreen({
    super.key,
    required this.controller,
    required this.stories,
  });

  @override
  State<StoryViewerScreen> createState() => _StoryViewerScreenState();
}

class _StoryViewerScreenState extends State<StoryViewerScreen> {
  final _replyCtrl = TextEditingController();
  Timer? _timer;
  int _index = 0;
  double _progress = 0.0;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    _markViewed();
    _startTicker();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _replyCtrl.dispose();
    super.dispose();
  }

  void _markViewed() {
    if (widget.stories.isEmpty) return;
    widget.controller.markStoryViewed(widget.stories[_index]);
  }

  void _startTicker() {
    _timer?.cancel();
    _progress = 0.0;
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (_paused || !mounted) return;
      setState(() {
        _progress += 0.01;
        if (_progress >= 1.0) {
          _nextStory();
        }
      });
    });
  }

  void _nextStory() {
    if (_index + 1 < widget.stories.length) {
      setState(() {
        _index++;
        _progress = 0.0;
      });
      _markViewed();
    } else {
      _timer?.cancel();
      if (mounted) Navigator.of(context).pop();
    }
  }

  void _prevStory() {
    if (_index > 0) {
      setState(() {
        _index--;
        _progress = 0.0;
      });
      _markViewed();
    } else {
      setState(() => _progress = 0.0);
    }
  }

  String _relativeTime(int ms) {
    final diff = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    return '${diff.inHours}h ago';
  }

  @override
  Widget build(BuildContext context) {
    final story = widget.stories[_index];
    final me = widget.controller.account?.username.toLowerCase() ?? '';
    final isOwn = story.authorUsername.toLowerCase() == me;
    final hasImage = story.kind == 'image' &&
        story.mediaLocalPath != null &&
        File(story.mediaLocalPath!).existsSync();

    return Scaffold(
      backgroundColor: hasImage ? Colors.black : Color(story.bgColorValue),
      body: SafeArea(
        child: GestureDetector(
          onLongPressStart: (_) => setState(() => _paused = true),
          onLongPressEnd: (_) => setState(() => _paused = false),
          onTapUp: (d) {
            final w = MediaQuery.of(context).size.width;
            if (d.localPosition.dx < w * 0.3) {
              _prevStory();
            } else {
              _nextStory();
            }
          },
          child: Stack(
            children: [
              Positioned.fill(
                child: hasImage
                    ? Center(child: Image.file(File(story.mediaLocalPath!)))
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28),
                          child: Text(
                            story.content,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
              ),
              if (hasImage && story.content.isNotEmpty)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 84,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      story.content,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                  ),
                ),
              Positioned(
                top: 10,
                left: 12,
                right: 12,
                child: Column(
                  children: [
                    Row(
                      children: List.generate(widget.stories.length, (i) {
                        final val = i < _index
                            ? 1.0
                            : i == _index
                                ? _progress.clamp(0.0, 1.0)
                                : 0.0;
                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: LinearProgressIndicator(
                              value: val,
                              minHeight: 3,
                              backgroundColor: Colors.white24,
                              color: Colors.white,
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        UserAvatar(
                          displayName: story.authorDisplayName,
                          avatarBase64: story.authorAvatarBase64,
                          radius: 18,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                story.authorDisplayName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                _relativeTime(story.createdAtMs),
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (isOwn)
                          IconButton(
                            onPressed: () {
                              setState(() => _paused = true);
                              showCreateStoryDialog(
                                context,
                                widget.controller,
                              ).whenComplete(() {
                                if (mounted) setState(() => _paused = false);
                              });
                            },
                            icon: const Icon(Icons.add_circle_outline, color: Colors.white),
                            tooltip: 'Add another status',
                          ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close, color: Colors.white),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 14,
                right: 14,
                bottom: 14,
                child: isOwn
                    ? Center(
                        child: FilledButton.tonalIcon(
                          onPressed: () async {
                            setState(() => _paused = true);
                            await showModalBottomSheet<void>(
                              context: context,
                              showDragHandle: true,
                              builder: (ctx) => SafeArea(
                                child: ListView(
                                  shrinkWrap: true,
                                  padding: const EdgeInsets.all(16),
                                  children: [
                                    Text(
                                      'Viewed by ${story.viewers.length}',
                                      style: Theme.of(ctx).textTheme.titleMedium,
                                    ),
                                    const SizedBox(height: 8),
                                    if (story.viewers.isEmpty)
                                      const Text('No views yet')
                                    else
                                      ...story.viewers.map(
                                        (v) => ListTile(
                                          dense: true,
                                          leading: const Icon(Icons.visibility_outlined),
                                          title: Text('@$v'),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                            if (mounted) setState(() => _paused = false);
                          },
                          icon: const Icon(Icons.visibility_outlined),
                          label: Text('Viewed by ${story.viewers.length}'),
                        ),
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _replyCtrl,
                              onTap: () => setState(() => _paused = true),
                              style: const TextStyle(color: Colors.white),
                              decoration: InputDecoration(
                                hintText: 'Reply to @${story.authorUsername}...',
                                hintStyle: const TextStyle(color: Colors.white70),
                                filled: true,
                                fillColor: Colors.black45,
                                isDense: true,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(24),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filled(
                            onPressed: () async {
                              final txt = _replyCtrl.text.trim();
                              if (txt.isEmpty) return;
                              await widget.controller.meshEngine.sendTextMessage(
                                story.authorUsername,
                                txt,
                                replyToId: story.id,
                                replyToSender: story.authorUsername,
                                replyToPreview:
                                    'Status: ${story.content.isNotEmpty ? story.content : "Photo"}',
                              );
                              if (!context.mounted) return;
                              _replyCtrl.clear();
                              Navigator.of(context).pop();
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Reply sent to @${story.authorUsername}'),
                                ),
                              );
                            },
                            icon: const Icon(Icons.send),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showCreateStoryDialog(
  BuildContext context,
  AppController controller,
) async {
  final textCtrl = TextEditingController();
  var selectedColor = kStoryColors.first;
  String? pickedImagePath;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setStateDialog) => AlertDialog(
        title: const Text('New 24-Hour Status'),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pickedImagePath != null)
                Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(
                        File(pickedImagePath!),
                        height: 150,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: IconButton.filled(
                        onPressed: () => setStateDialog(() => pickedImagePath = null),
                        icon: const Icon(Icons.close, size: 16),
                      ),
                    ),
                  ],
                )
              else
                Wrap(
                  spacing: 8,
                  children: kStoryColors.map((c) {
                    return InkWell(
                      onTap: () => setStateDialog(() => selectedColor = c),
                      child: CircleAvatar(
                        radius: 14,
                        backgroundColor: Color(c),
                        child: selectedColor == c
                            ? const Icon(Icons.check, size: 15, color: Colors.white)
                            : null,
                      ),
                    );
                  }).toList(),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: textCtrl,
                maxLines: 3,
                onChanged: (_) => setStateDialog(() {}),
                decoration: InputDecoration(
                  labelText: pickedImagePath != null
                      ? 'Optional photo caption'
                      : 'What is happening offline?',
                ),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () async {
                  final picked =
                      await ImagePicker().pickImage(source: ImageSource.gallery);
                  if (picked != null) {
                    setStateDialog(() => pickedImagePath = picked.path);
                  }
                },
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Choose Photo Instead'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: (pickedImagePath == null && textCtrl.text.trim().isEmpty)
                ? null
                : () async {
                    final content = textCtrl.text.trim();
                    final img = pickedImagePath;
                    final bg = selectedColor;
                    Navigator.of(ctx).pop();
                    await controller.postStory(
                      kind: img != null ? 'image' : 'text',
                      content: content,
                      bgColorValue: bg,
                      imagePath: img,
                    );
                  },
            child: const Text('Post Status'),
          ),
        ],
      ),
    ),
  );
  textCtrl.dispose();
}
