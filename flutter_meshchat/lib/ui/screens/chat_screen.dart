import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/location/offline_location_helper.dart';
import '../../core/theme/app_theme.dart';
import '../../models/mesh_models.dart';
import '../../network/platform_bridge.dart';
import '../../services/media_download_service.dart';
import '../../services/permission_service.dart';
import '../../services/voice_note_service.dart';
import '../../state/app_controller.dart';
import '../widgets/identity_badge.dart';
import '../widgets/media_segment_picker_dialog.dart';
import '../widgets/message_widgets.dart';
import '../widgets/satellite_lock_dialog.dart';
import '../widgets/user_avatar.dart';
import 'shared_media_screen.dart';
import 'tactical_radar_screen.dart';

class ChatScreen extends StatefulWidget {
  final AppController controller;
  final PeerContact? peer;
  final MeshGroup? group;
  final VoidCallback? onBack;

  const ChatScreen({
    super.key,
    required this.controller,
    this.peer,
    this.group,
    this.onBack,
  }) : assert(peer != null || group != null);

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _msgCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final _picker = ImagePicker();
  final VoiceNoteService _voiceNoteService = VoiceNoteService();

  final Map<String, GlobalKey> _msgKeys = {};
  final Set<String> _downloadingIds = {};

  ChatMessage? _replyingTo;
  ChatMessage? _editingMessage;
  bool _hasTypedText = false;
  bool _searchVisible = false;
  String _searchQuery = '';
  int _activeMatchCursor = 0;
  int _olderDbMatchesCount = 0;

  Timer? _typingIdleTimer;
  DateTime? _lastTypingSentAt;
  bool _dragCancellingVoice = false;
  bool _wasShowingTypingBubble = false;

  StreamSubscription<double>? _compassSub;
  StreamSubscription<GpsFix>? _gpsSub;
  double? _compassHeading;
  Map<String, double>? _myLocation;
  bool _locationLoaded = false;

  bool get _isGroup => widget.group != null;
  String get _conversationKey =>
      _isGroup ? widget.group!.peerKey : widget.peer!.username;

  @override
  void initState() {
    super.initState();
    _msgCtrl.addListener(_handleComposerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _ensureCompassAndLocationIfNeeded();
    });
  }

  @override
  void didUpdateWidget(covariant ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.peer?.username != widget.peer?.username ||
        oldWidget.group?.groupId != widget.group?.groupId) {
      _typingIdleTimer?.cancel();
      _lastTypingSentAt = null;
      _replyingTo = null;
      _editingMessage = null;
      _searchVisible = false;
      _searchQuery = '';
      _olderDbMatchesCount = 0;
      _searchCtrl.clear();
      _msgKeys.clear();
      _locationLoaded = false;
    }
    _ensureCompassAndLocationIfNeeded();
  }

  @override
  void dispose() {
    if (_typingIdleTimer?.isActive == true) {
      unawaited(widget.controller.sendTyping(_conversationKey, false));
    }
    _typingIdleTimer?.cancel();
    _compassSub?.cancel();
    _gpsSub?.cancel();
    _msgCtrl.removeListener(_handleComposerChanged);
    _msgCtrl.dispose();
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    _voiceNoteService.dispose();
    super.dispose();
  }

  void _ensureCompassAndLocationIfNeeded() {
    final hasLoc = widget.controller.activeMessages
        .any((m) => m.kind == MessageKind.location && !m.isDeleted);
    if (!hasLoc) return;

    final cached = widget.controller.bestAvailableGps;
    if (cached != null &&
        OfflineLocationHelper.isValidCoordinate(cached.lat, cached.lng)) {
      final prevLat = _myLocation?['lat'];
      final prevLng = _myLocation?['lng'];
      if (prevLat == null ||
          prevLng == null ||
          (prevLat - cached.lat).abs() > 1e-6 ||
          (prevLng - cached.lng).abs() > 1e-6) {
        _myLocation = cached.toSimpleMap();
      }
    }

    if (!_locationLoaded) {
      _locationLoaded = true;
      if (widget.controller.settings.offlineGpsEnabled && Platform.isAndroid) {
        unawaited(() async {
          await PlatformBridge.startGpsPolling();
          final loc = await PlatformBridge.getCurrentGpsLocation();
          if (mounted &&
              loc != null &&
              OfflineLocationHelper.isValidCoordinate(loc['lat'], loc['lng'])) {
            setState(() => _myLocation = loc);
          }
        }());
      }
    }

    if (_gpsSub == null &&
        Platform.isAndroid &&
        widget.controller.settings.offlineGpsEnabled) {
      _gpsSub = PlatformBridge.gpsLocationStream().listen((fix) {
        if (!mounted ||
            !OfflineLocationHelper.isValidCoordinate(fix.lat, fix.lng)) {
          return;
        }
        setState(() {
          _myLocation = fix.toSimpleMap();
        });
      });
    }

    if (_compassSub == null && Platform.isAndroid) {
      _compassSub = PlatformBridge.compassHeadingStream().listen((rawDeg) {
        if (!mounted) return;
        final smoothed = OfflineLocationHelper.smoothAngleDegrees(
          _compassHeading,
          rawDeg,
          alpha: 0.24,
        );
        if (_compassHeading == null ||
            OfflineLocationHelper.angularDiffDegrees(
                  smoothed,
                  _compassHeading!,
                ) >=
                0.8) {
          setState(() => _compassHeading = smoothed);
        }
      });
    }
  }

  void _handleComposerChanged() {
    final hasText = _msgCtrl.text.trim().isNotEmpty;
    if (hasText != _hasTypedText) {
      setState(() => _hasTypedText = hasText);
    }
    if (_editingMessage != null) return;

    if (hasText) {
      final now = DateTime.now();
      if (_lastTypingSentAt == null ||
          now.difference(_lastTypingSentAt!).inMilliseconds >= 2000) {
        _lastTypingSentAt = now;
        unawaited(widget.controller.sendTyping(_conversationKey, true));
      }
      _typingIdleTimer?.cancel();
      _typingIdleTimer = Timer(const Duration(milliseconds: 2500), () {
        _lastTypingSentAt = null;
        unawaited(widget.controller.sendTyping(_conversationKey, false));
      });
    } else if (_lastTypingSentAt != null) {
      _typingIdleTimer?.cancel();
      _lastTypingSentAt = null;
      unawaited(widget.controller.sendTyping(_conversationKey, false));
    }
  }

  GlobalKey _keyForMessage(String id) =>
      _msgKeys.putIfAbsent(id, () => GlobalKey());

  void _scrollToMessage(String id) {
    final ctx = _msgKeys[id]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        alignment: 0.3,
      );
    }
  }

  Future<void> _pickAndSendPhoto() async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    final reply = _replyingTo;
    setState(() => _replyingTo = null);
    if (_isGroup) {
      await widget.controller.meshEngine.sendGroupImageMessage(
        widget.group!,
        picked.path,
        replyToId: reply?.id,
        replyToSender: reply?.senderId,
        replyToPreview: reply != null ? _previewForReply(reply) : null,
      );
    } else {
      await widget.controller.meshEngine.sendImageMessage(
        widget.peer!.username,
        picked.path,
        replyToId: reply?.id,
        replyToSender: reply?.senderId,
        replyToPreview: reply != null ? _previewForReply(reply) : null,
      );
    }
    unawaited(widget.controller.playSendPopSound());
  }

  Future<void> _pickAndSendVideo() async {
    String? path;
    if (Platform.isAndroid || Platform.isIOS) {
      final picked = await _picker.pickVideo(source: ImageSource.gallery);
      path = picked?.path;
    } else {
      try {
        final res = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['mp4', 'mov', 'mkv', 'webm', 'avi'],
        );
        path = res?.files.single.path;
      } catch (_) {
        final picked = await _picker.pickVideo(source: ImageSource.gallery);
        path = picked?.path;
      }
    }
    if (path == null || path.isEmpty) return;

    List<int>? selectedSegments;
    final srcFile = File(path);
    if (await srcFile.exists()) {
      final sizeBytes = await srcFile.length();
      if (sizeBytes > MeshPacket.relaySegmentSizeBytes) {
        final segments = await widget.controller.inspectMediaSegments(
          path,
          _conversationKey,
        );
        if (!mounted) return;
        selectedSegments = await MediaSegmentPickerDialog.show(
          context,
          fileName: path.split(Platform.pathSeparator).last,
          totalSizeBytes: sizeBytes,
          segments: segments,
        );
        if (selectedSegments == null || selectedSegments.isEmpty) return;
      }
    }

    final reply = _replyingTo;
    setState(() => _replyingTo = null);

    final err = _isGroup
        ? await widget.controller.meshEngine.sendGroupVideoMessage(
            widget.group!,
            path,
            selectedSegments: selectedSegments,
            replyToId: reply?.id,
            replyToSender: reply?.senderId,
            replyToPreview: reply != null ? _previewForReply(reply) : null,
          )
        : await widget.controller.meshEngine.sendVideoMessage(
            widget.peer!.username,
            path,
            selectedSegments: selectedSegments,
            replyToId: reply?.id,
            replyToSender: reply?.senderId,
            replyToPreview: reply != null ? _previewForReply(reply) : null,
          );
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    } else if (err == null) {
      unawaited(widget.controller.playSendPopSound());
    }
  }

  Future<void> _pickAndSendFile() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = res?.files.single.path;
    if (path == null || path.isEmpty) return;

    List<int>? selectedSegments;
    final srcFile = File(path);
    if (await srcFile.exists()) {
      final sizeBytes = await srcFile.length();
      if (sizeBytes > MeshPacket.relaySegmentSizeBytes) {
        final segments = await widget.controller.inspectMediaSegments(
          path,
          _conversationKey,
        );
        if (!mounted) return;
        selectedSegments = await MediaSegmentPickerDialog.show(
          context,
          fileName: path.split(Platform.pathSeparator).last,
          totalSizeBytes: sizeBytes,
          segments: segments,
        );
        if (selectedSegments == null || selectedSegments.isEmpty) return;
      }
    }

    final reply = _replyingTo;
    setState(() => _replyingTo = null);

    final err = _isGroup
        ? await widget.controller.meshEngine.sendGroupFileMessage(
            widget.group!,
            path,
            selectedSegments: selectedSegments,
            replyToId: reply?.id,
            replyToSender: reply?.senderId,
            replyToPreview: reply != null ? _previewForReply(reply) : null,
          )
        : await widget.controller.meshEngine.sendFileMessage(
            widget.peer!.username,
            path,
            selectedSegments: selectedSegments,
            replyToId: reply?.id,
            replyToSender: reply?.senderId,
            replyToPreview: reply != null ? _previewForReply(reply) : null,
          );
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    } else if (err == null) {
      unawaited(widget.controller.playSendPopSound());
    }
  }

  Future<void> _shareOfflineLocation() async {
    final ctrl = widget.controller;
    var startManual = false;

    if (!ctrl.settings.offlineGpsEnabled) {
      if (!mounted) return;
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Offline GPS is OFF'),
          content: const Text(
            'Offline GPS & Location Sharing is currently turned OFF in Emergency & Radar Controls to save battery. Turn it ON now or enter coordinates manually?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('cancel'),
              child: const Text('Cancel'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop('manual'),
              child: const Text('Manual Coords'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('enable'),
              child: const Text('Turn On GPS'),
            ),
          ],
        ),
      );
      if (choice == 'enable') {
        await ctrl.updateSettings(
          ctrl.settings.copyWith(offlineGpsEnabled: true),
        );
      } else if (choice == 'manual') {
        startManual = true;
      } else {
        return;
      }
    }

    if (!startManual && Platform.isAndroid) {
      final ok = await PermissionService.requestLocationPermission();
      if (!ok) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Location permission is needed to read offline GPS.'),
            ),
          );
        }
        return;
      }
    }

    if (!mounted) return;
    final picked = await showSatelliteLockShareDialog(
      context,
      ctrl,
      startManual: startManual,
    );
    if (picked == null || !mounted) return;

    setState(() {
      _myLocation = {
        'lat': picked.lat,
        'lng': picked.lng,
        'accuracy': picked.accuracy,
      };
    });

    final reply = _replyingTo;
    setState(() => _replyingTo = null);
    if (_isGroup) {
      await ctrl.meshEngine.sendGroupLocationMessage(
        widget.group!,
        lat: picked.lat,
        lng: picked.lng,
        accuracy: picked.accuracy,
        label: picked.label,
        replyToId: reply?.id,
        replyToSender: reply?.senderId,
        replyToPreview: reply != null ? _previewForReply(reply) : null,
      );
    } else {
      await ctrl.meshEngine.sendLocationMessage(
        widget.peer!.username,
        lat: picked.lat,
        lng: picked.lng,
        accuracy: picked.accuracy,
        label: picked.label,
        replyToId: reply?.id,
        replyToSender: reply?.senderId,
        replyToPreview: reply != null ? _previewForReply(reply) : null,
      );
    }
    unawaited(ctrl.playSendPopSound());
  }

  Future<void> _showCreatePollDialog() async {
    final qCtrl = TextEditingController();
    final optionCtrls = [
      TextEditingController(),
      TextEditingController(),
    ];
    var allowMultiple = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final validOpts = optionCtrls
              .map((c) => c.text.trim())
              .where((t) => t.isNotEmpty)
              .toList();
          final canSend = qCtrl.text.trim().isNotEmpty && validOpts.length >= 2;
          return AlertDialog(
            title: const Text('Create Offline Poll'),
            content: SizedBox(
              width: 340,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: qCtrl,
                      onChanged: (_) => setDialogState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Question',
                        hintText: 'Where should we meet?',
                      ),
                    ),
                    const SizedBox(height: 12),
                    ...List.generate(optionCtrls.length, (i) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: TextField(
                          controller: optionCtrls[i],
                          onChanged: (_) => setDialogState(() {}),
                          decoration: InputDecoration(
                            labelText: 'Option ${i + 1}',
                            suffixIcon: optionCtrls.length > 2
                                ? IconButton(
                                    icon: const Icon(Icons.close, size: 18),
                                    onPressed: () {
                                      setDialogState(() {
                                        optionCtrls.removeAt(i).dispose();
                                      });
                                    },
                                  )
                                : null,
                          ),
                        ),
                      );
                    }),
                    if (optionCtrls.length < 6)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => setDialogState(
                            () => optionCtrls.add(TextEditingController()),
                          ),
                          icon: const Icon(Icons.add),
                          label: const Text('Add Option'),
                        ),
                      ),
                    SwitchListTile(
                      dense: true,
                      title: const Text('Allow multiple answers'),
                      value: allowMultiple,
                      onChanged: (v) => setDialogState(() => allowMultiple = v),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: canSend
                    ? () async {
                        final question = qCtrl.text.trim();
                        final opts = List<String>.from(validOpts);
                        final multi = allowMultiple;
                        Navigator.of(ctx).pop();
                        if (_isGroup) {
                          await widget.controller.meshEngine
                              .sendGroupPollMessage(
                            widget.group!,
                            question: question,
                            options: opts,
                            allowMultiple: multi,
                          );
                        } else {
                          await widget.controller.meshEngine.sendPollMessage(
                            widget.peer!.username,
                            question: question,
                            options: opts,
                            allowMultiple: multi,
                          );
                        }
                        unawaited(widget.controller.playSendPopSound());
                      }
                    : null,
                child: const Text('Send Poll'),
              ),
            ],
          );
        },
      ),
    );
    qCtrl.dispose();
    for (final c in optionCtrls) {
      c.dispose();
    }
  }

  Future<void> _openAttachmentSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.photo_outlined)),
              title: const Text('Photo (Compressed)'),
              onTap: () {
                Navigator.of(ctx).pop();
                _pickAndSendPhoto();
              },
            ),
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.videocam_outlined)),
              title: const Text('Video (.mp4 • up to 500 MB)'),
              onTap: () {
                Navigator.of(ctx).pop();
                _pickAndSendVideo();
              },
            ),
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.attach_file)),
              title: const Text('Document / File (PDF, ZIP, APK • up to 500 MB)'),
              onTap: () {
                Navigator.of(ctx).pop();
                _pickAndSendFile();
              },
            ),
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.location_on_outlined)),
              title: const Text('Share Offline Location'),
              onTap: () {
                Navigator.of(ctx).pop();
                _shareOfflineLocation();
              },
            ),
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.poll_outlined)),
              title: const Text('Create Poll'),
              onTap: () {
                Navigator.of(ctx).pop();
                _showCreatePollDialog();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _downloadMessageMedia(ChatMessage msg) async {
    if (_downloadingIds.contains(msg.id)) return;
    setState(() => _downloadingIds.add(msg.id));
    final res = await MediaDownloadService.saveToDevice(msg);
    if (res.ok) {
      await widget.controller.markMediaDownloaded(
        messageId: msg.id,
        savedPath: res.savedPath,
        conversationKey: _conversationKey,
      );
    }
    if (!mounted) return;
    setState(() => _downloadingIds.remove(msg.id));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.ok ? 'Saved to ${res.displayLocation}' : (res.error ?? 'Save failed'),
        ),
        action: res.ok && res.savedPath.isNotEmpty
            ? SnackBarAction(
                label: 'Open',
                onPressed: () => MediaDownloadService.openSaved(
                  res.savedPath,
                  mimeType: res.mimeType,
                ),
              )
            : null,
      ),
    );
  }

  Future<void> _showForwardDialog(ChatMessage msg) async {
    final targets = <({String key, String title, bool isGroup})>[
      for (final g in widget.controller.groups)
        (key: g.peerKey, title: 'Group: ${g.groupName}', isGroup: true),
      for (final f in widget.controller.friends)
        (
          key: f.username,
          title: '${f.displayName} #${f.shortTag} (@${f.username})',
          isGroup: false,
        ),
    ];

    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No saved friends or groups to forward to.')),
      );
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Forward Message To'),
        content: SizedBox(
          width: 340,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: targets.length,
              itemBuilder: (_, i) {
                final t = targets[i];
                return ListTile(
                  leading: Icon(t.isGroup ? Icons.groups : Icons.person_outline),
                  title: Text(t.title),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    final err = await widget.controller.forwardMessage(msg, t.key);
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(err ?? 'Forwarded to ${t.title}'),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  Future<void> _showDeleteMessageMenu(ChatMessage message) async {
    final canForEveryone = message.isOutgoing && !message.isDeleted;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Message?'),
        content: Text(
          message.kind == MessageKind.text
              ? '"${message.content}"'
              : 'Remove this ${message.kind.name} message?',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('local'),
            child: const Text('Delete for Me'),
          ),
          if (canForEveryone)
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(ctx).pop('everyone'),
              child: const Text('Delete for Everyone'),
            ),
        ],
      ),
    );
    if (choice == null) return;

    await widget.controller.meshEngine.deleteMessage(
      peerUsername: _conversationKey,
      messageId: message.id,
      forEveryone: canForEveryone && choice == 'everyone',
    );
  }

  Future<void> _showAddMembersDialog(MeshGroup group) async {
    final existing = MeshGroup.sanitizeMembers(group.members).toSet();
    final selfUser = widget.controller.account?.username.trim().toLowerCase() ?? '';
    final candidateMap =
        <String, ({String displayName, String tag, bool verified})>{};
    for (final p in widget.controller.peers) {
      final u = p.username.trim().toLowerCase();
      if (u != selfUser &&
          !MeshGroup.isTemporaryBleId(u) &&
          !existing.contains(u)) {
        candidateMap[u] = (
          displayName: p.displayName,
          tag: p.shortTag,
          verified: p.isFriend,
        );
      }
    }
    for (final d in widget.controller.meshEngine.discoveredPeers) {
      final u = d.username.trim().toLowerCase();
      if (u != selfUser &&
          !MeshGroup.isTemporaryBleId(u) &&
          !existing.contains(u)) {
        candidateMap.putIfAbsent(
          u,
          () => (
            displayName: d.displayName,
            tag: d.shortTag,
            verified: widget.controller.isVerifiedPeer(u),
          ),
        );
      }
    }

    if (candidateMap.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All known friends are already in this group.'),
        ),
      );
      return;
    }

    final candidateEntries = candidateMap.entries.toList();
    final selected = <String>{};
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Add Friends to ${group.groupName}'),
          content: SizedBox(
            width: 340,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: candidateEntries.length,
                itemBuilder: (ctx, idx) {
                  final e = candidateEntries[idx];
                  return CheckboxListTile(
                    dense: true,
                    value: selected.contains(e.key),
                    title: PeerIdentityTitle(
                      displayName: e.value.displayName,
                      shortTag: e.value.tag,
                      isVerified: e.value.verified,
                      compactBadge: true,
                    ),
                    subtitle: Text('@${e.key}'),
                    onChanged: (val) {
                      setDialogState(() {
                        if (val == true) {
                          selected.add(e.key);
                        } else {
                          selected.remove(e.key);
                        }
                      });
                    },
                  );
                },
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: selected.isEmpty
                  ? null
                  : () async {
                      Navigator.of(ctx).pop();
                      await widget.controller.addMembersToGroup(
                        group.groupId,
                        selected.toList(),
                      );
                    },
              icon: const Icon(Icons.person_add),
              label: const Text('Add'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleChatMenu(String action) async {
    if (action == 'search') {
      setState(() {
        _searchVisible = !_searchVisible;
        if (!_searchVisible) {
          _searchQuery = '';
          _searchCtrl.clear();
        }
      });
      return;
    }

    if (action == 'shared_media') {
      final title = _isGroup ? widget.group!.groupName : widget.peer!.displayName;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SharedMediaScreen(
            controller: widget.controller,
            conversationKey: _conversationKey,
            title: title,
          ),
        ),
      );
      return;
    }

    if (action == 'toggle_mute') {
      if (_isGroup) {
        final g = widget.group!;
        await widget.controller.toggleGroupMute(g.groupId, !g.isMuted);
      } else {
        final p = widget.peer!;
        await widget.controller.togglePeerMute(p.username, !p.isMuted);
      }
      return;
    }

    if (_isGroup) {
      final group = widget.group!;
      if (action == 'add_members') {
        await _showAddMembersDialog(group);
      } else if (action == 'group_info') {
        final cleanMembers = MeshGroup.sanitizeMembers(group.members);
        final selfLower =
            widget.controller.account?.username.trim().toLowerCase() ?? '';
        final isAdmin = selfLower.isNotEmpty &&
            selfLower == group.effectiveAdminPeerId;
        final deleteForAll = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('${group.groupName} (${cleanMembers.length} members)'),
            content: SizedBox(
              width: 320,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: cleanMembers.length,
                      itemBuilder: (ctx, idx) {
                        final m = cleanMembers[idx];
                        final peer = widget.controller.findPeer(m);
                        final isSelf = m == selfLower;
                        final isMemberAdmin = m == group.effectiveAdminPeerId;
                        final displayName = isSelf
                            ? (widget.controller.account?.displayName ?? m)
                            : (peer?.displayName ?? m);
                        final tag = isSelf
                            ? (widget.controller.account?.shortTag ??
                                widget.controller.tagForPeer(m))
                            : widget.controller.tagForPeer(m);
                        final verified =
                            isSelf || widget.controller.isVerifiedPeer(m);
                        return ListTile(
                          dense: true,
                          leading: Icon(
                            isMemberAdmin
                                ? Icons.admin_panel_settings_outlined
                                : Icons.person_outline,
                          ),
                          title: PeerIdentityTitle(
                            displayName: displayName,
                            shortTag: tag,
                            isVerified: verified,
                            compactBadge: true,
                          ),
                          subtitle: Text(
                            isSelf
                                ? (isMemberAdmin ? '@$m (You • Admin)' : '@$m (You)')
                                : (isMemberAdmin ? '@$m (Admin)' : '@$m'),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Group call limited to 2 hops',
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            actions: [
              if (isAdmin)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(ctx).colorScheme.error,
                  ),
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Delete Group for Everyone'),
                ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Close'),
              ),
            ],
          ),
        );
        if (deleteForAll == true && mounted) {
          await _handleChatMenu('delete_group_everyone');
        }
      } else if (action == 'clear') {
        final confirm = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Clear Group History?'),
            content: Text(
              'Delete all local messages and media in ${group.groupName}?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Clear Chat'),
              ),
            ],
          ),
        );
        if (confirm == true) {
          await widget.controller.clearGroupChat(group.groupId);
        }
      } else if (action == 'delete_group_everyone') {
        final selfLower =
            widget.controller.account?.username.trim().toLowerCase() ?? '';
        if (selfLower != group.effectiveAdminPeerId) return;
        final confirm = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete Group for Everyone?'),
            content: Text(
              'This broadcasts a signed deletion notice so "${group.groupName}" and its chat are removed on all reachable members\' devices.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError,
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Delete for Everyone'),
              ),
            ],
          ),
        );
        if (confirm == true) {
          await widget.controller.deleteGroupForEveryone(group);
        }
      } else if (action == 'delete_group') {
        final confirm = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete Group & Chat?'),
            content: Text(
              'Remove group "${group.groupName}" and delete its messages from this device?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError,
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Delete Group'),
              ),
            ],
          ),
        );
        if (confirm == true) {
          await widget.controller.deleteGroupAndChat(group.groupId);
        }
      }
      return;
    }

    final peer = widget.peer!;
    if (action == 'clear') {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Clear Chat History?'),
          content: Text(
            'This will delete all messages and media with ${peer.displayName} (@${peer.username}) on this device.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Clear Chat'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        await widget.controller.clearChat(peer.username);
      }
    } else if (action == 'delete_friend') {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Delete Friend & Chat?'),
          content: Text(
            'Remove ${peer.displayName} (@${peer.username}) from Friends & Saved Chats and wipe all conversation history?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        await widget.controller.deleteFriendAndChat(peer.username);
      }
    } else if (action == 'block_user') {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Block User & Ignore Node?'),
          content: Text(
            'MeshChat will silently drop all packets, SOS alerts, calls, and discovery beacons from ${peer.displayName} (@${peer.username}). You can unblock them later in Settings.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Block Node'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        final messenger = ScaffoldMessenger.of(context);
        await widget.controller.blockUser(
          peer.username,
          displayName: peer.displayName,
        );
        widget.onBack?.call();
        messenger.showSnackBar(
          SnackBar(
            content: Text('Blocked @${peer.username}. Packets will be ignored.'),
          ),
        );
      }
    }
  }

  Future<void> _finishVoiceRecordingAndSend() async {
    final rec = await _voiceNoteService.stopAndSaveRecording();
    if (rec == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Hold microphone button to record a voice message.'),
          ),
        );
      }
      return;
    }
    final quantizedWave = rec.waveform
        .map((e) => (e * 100).round().clamp(10, 100))
        .toList();
    final reply = _replyingTo;
    setState(() => _replyingTo = null);

    if (_isGroup) {
      await widget.controller.meshEngine.sendGroupVoiceNoteMessage(
        widget.group!,
        localPath: rec.filePath,
        durationMs: rec.durationMs,
        fileSizeBytes: rec.fileSizeBytes,
        waveform: quantizedWave,
        replyToId: reply?.id,
        replyToSender: reply?.senderId,
        replyToPreview: reply != null ? _previewForReply(reply) : null,
      );
    } else {
      await widget.controller.meshEngine.sendVoiceNoteMessage(
        widget.peer!.username,
        localPath: rec.filePath,
        durationMs: rec.durationMs,
        fileSizeBytes: rec.fileSizeBytes,
        waveform: quantizedWave,
        replyToId: reply?.id,
        replyToSender: reply?.senderId,
        replyToPreview: reply != null ? _previewForReply(reply) : null,
      );
    }
    unawaited(widget.controller.playSendPopSound());
  }

  String _previewForReply(ChatMessage msg) {
    return switch (msg.kind) {
      MessageKind.image => '📷 Photo',
      MessageKind.video => '🎥 Video: ${msg.content}',
      MessageKind.audio => '🎤 Voice message',
      MessageKind.file => '📎 ${msg.content}',
      MessageKind.location => '📍 ${msg.content}',
      MessageKind.poll => '📊 ${msg.content}',
      MessageKind.text => msg.content,
    };
  }

  String _formatLastSeen(int lastSeenMs) {
    if (lastSeenMs <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(lastSeenMs);
    final now = DateTime.now();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final today = DateTime(now.year, now.month, now.day);
    final seenDay = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(seenDay).inDays;
    if (diffDays == 0) return '$hh:$mm';
    if (diffDays == 1) return 'Yesterday $hh:$mm';
    final dd = dt.day.toString().padLeft(2, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    return '$dd/$mo $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final messages = widget.controller.activeMessages;
    final peer = widget.peer;
    final group = widget.group;
    final selfUsername = widget.controller.account?.username ?? '';
    final isMuted = _isGroup ? group!.isMuted : peer!.isMuted;

    final isPeerTyping =
        !_isGroup && widget.controller.meshEngine.isPeerTyping(peer!.username);
    final groupTyping =
        _isGroup ? widget.controller.meshEngine.groupTypingSummary(group!.groupId) : null;
    final groupTypers = _isGroup
        ? widget.controller.meshEngine.groupTypingSenders(group!.groupId)
        : const <String>[];
    final showTypingBubble = isPeerTyping || groupTyping != null;
    final typingSenderLabel = _isGroup && groupTypers.isNotEmpty
        ? (groupTypers.length == 1
            ? '@${groupTypers.first}'
            : groupTypers.map((u) => '@$u').join(', '))
        : null;
    final liveViaSummary = peer != null
        ? (widget.controller.meshEngine.routeViaSummaryForPeer(peer.username) ??
            peer.viaPeerName)
        : null;
    if (showTypingBubble && !_wasShowingTypingBubble) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollCtrl.hasClients) return;
        final pos = _scrollCtrl.position;
        if (pos.maxScrollExtent - pos.pixels < 160) {
          _scrollCtrl.animateTo(
            pos.maxScrollExtent,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
    _wasShowingTypingBubble = showTypingBubble;

    final pinnedMessages =
        messages.where((m) => m.isPinned && !m.isDeleted).toList();
    final latestPinned = pinnedMessages.isNotEmpty ? pinnedMessages.last : null;

    final matchedIds = _searchQuery.trim().isEmpty
        ? const <String>[]
        : messages
            .where(
              (m) =>
                  !m.isDeleted &&
                  m.content.toLowerCase().contains(_searchQuery.toLowerCase()),
            )
            .map((m) => m.id)
            .toList();
    final safeCursor = matchedIds.isEmpty
        ? 0
        : _activeMatchCursor.clamp(0, matchedIds.length - 1);
    final activeMatchId =
        matchedIds.isEmpty ? null : matchedIds[safeCursor];

    return Column(
      children: [
        Material(
          color: theme.colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                if (widget.onBack != null)
                  IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: widget.onBack,
                  ),
                if (group != null)
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: theme.colorScheme.primaryContainer,
                    foregroundColor: theme.colorScheme.onPrimaryContainer,
                    child: const Icon(Icons.groups),
                  )
                else
                  UserAvatar(
                    displayName: peer!.displayName,
                    avatarBase64: peer.avatarBase64,
                    isOnline: peer.isActiveOnline,
                    showStatusDot: true,
                    onlineDotColor: AppTheme.meshAccentMint,
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: group != null
                                ? Text(
                                    group.groupName,
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  )
                                : PeerIdentityTitle(
                                    displayName: peer!.displayName,
                                    shortTag: peer.shortTag,
                                    isVerified: peer.isFriend,
                                    compactBadge: true,
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                          ),
                          if (isMuted) ...[
                            const SizedBox(width: 6),
                            Icon(
                              Icons.notifications_off_outlined,
                              size: 15,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ],
                        ],
                      ),
                      Text(
                        isPeerTyping
                            ? 'typing...'
                            : (groupTyping != null)
                                ? groupTyping
                                : group != null
                                    ? () {
                                        final clean = MeshGroup.sanitizeMembers(
                                          group.members,
                                        );
                                        return '${clean.length} members • @${clean.take(4).join(", @")}${clean.length > 4 ? "…" : ""}';
                                      }()
                                    : peer!.reachability ==
                                            PeerReachability.directWifi
                                        ? '@${peer.username} • Online (Wi-Fi)'
                                        : peer.reachability ==
                                                PeerReachability.meshRelay
                                            ? '@${peer.username} • Online • ${peer.hopCount} ${peer.hopCount == 1 ? "hop" : "hops"} away${liveViaSummary != null && liveViaSummary.isNotEmpty ? " (via $liveViaSummary)" : ""}'
                                            : '@${peer.username} • Offline${peer.lastSeenMs > 0 ? " • Last seen ${_formatLastSeen(peer.lastSeenMs)}" : " (Queued on send)"}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: (isPeerTyping || groupTyping != null)
                              ? AppTheme.meshAccentMint
                              : peer?.reachability == PeerReachability.meshRelay
                                  ? AppTheme.meshAccentMint
                                  : theme.colorScheme.onSurfaceVariant,
                          fontStyle: (isPeerTyping || groupTyping != null)
                              ? FontStyle.italic
                              : FontStyle.normal,
                          fontWeight: (isPeerTyping ||
                                  groupTyping != null ||
                                  peer?.reachability ==
                                      PeerReachability.meshRelay)
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (peer != null) ...[
                  Builder(
                    builder: (context) {
                      final engine = widget.controller.meshEngine;
                      final hasWifi = (peer.effectiveWifiIp != null &&
                              peer.effectiveWifiIp!.isNotEmpty) ||
                          peer.reachability == PeerReachability.directWifi ||
                          peer.reachability == PeerReachability.meshRelay ||
                          engine.hasWifiOrUdpTarget(peer.username);
                      final hasBle = (peer.effectiveBleDeviceId != null &&
                              peer.effectiveBleDeviceId!.isNotEmpty) ||
                          engine.hasBlePeer(peer.username);
                      final canCall = peer.isFriend && (hasWifi || hasBle);
                      final isBleFallback = !hasWifi && hasBle;
                      final blockedNotice = !peer.isFriend
                          ? 'Save this sender as a Friend to enable Voice & Video calls.'
                          : 'Friend is offline — move within Wi-Fi or Bluetooth range to call.';
                      void showCallRestriction() {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(blockedNotice)),
                        );
                      }

                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: canCall
                                ? (peer.hopCount > 1
                                    ? 'Mesh Relay Video Call (${peer.hopCount} Hops)'
                                    : isBleFallback
                                        ? 'Video Call (BLE Audio + Wi-Fi Auto-Handoff)'
                                        : 'Wi-Fi Video Call')
                                : blockedNotice,
                            icon: Icon(
                              Icons.videocam_outlined,
                              color: !canCall
                                  ? theme.colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.45)
                                  : null,
                            ),
                            onPressed: canCall
                                ? () => widget.controller.meshEngine
                                    .startVideoCall(peer)
                                : showCallRestriction,
                          ),
                          IconButton(
                            tooltip: canCall
                                ? (peer.hopCount > 1
                                    ? 'Mesh Relay Voice Call (${peer.hopCount} Hops)'
                                    : isBleFallback
                                        ? 'BLE Fallback Voice Call (Wi-Fi Auto-Handoff)'
                                        : 'Wi-Fi Voice Call')
                                : blockedNotice,
                            icon: Icon(
                              Icons.call,
                              color: !canCall
                                  ? theme.colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.45)
                                  : null,
                            ),
                            onPressed: canCall
                                ? () => widget.controller.meshEngine
                                    .startVoiceCall(peer)
                                : showCallRestriction,
                          ),
                        ],
                      );
                    },
                  ),
                ] else if (group != null) ...[
                  IconButton(
                    tooltip: 'Group Voice Call (Max 2 Hops)',
                    icon: const Icon(Icons.call),
                    onPressed: () => widget.controller.meshEngine
                        .startGroupVoiceCall(group),
                  ),
                ],
                PopupMenuButton<String>(
                  tooltip: 'Chat Options',
                  icon: const Icon(Icons.more_vert),
                  onSelected: _handleChatMenu,
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'search',
                      child: ListTile(
                        dense: true,
                        leading: Icon(Icons.search),
                        title: Text('Search in Chat'),
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'shared_media',
                      child: ListTile(
                        dense: true,
                        leading: Icon(Icons.perm_media_outlined),
                        title: Text('Shared Media & Files'),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'toggle_mute',
                      child: ListTile(
                        dense: true,
                        leading: Icon(
                          isMuted
                              ? Icons.notifications_active_outlined
                              : Icons.notifications_off_outlined,
                        ),
                        title: Text(
                          isMuted ? 'Unmute Notifications' : 'Mute Notifications',
                        ),
                      ),
                    ),
                    if (group != null) ...[
                      const PopupMenuItem(
                        value: 'group_info',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.info_outline),
                          title: Text('Group Info & Members'),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'add_members',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.person_add_outlined),
                          title: Text('Add Friends to Group'),
                        ),
                      ),
                    ],
                    const PopupMenuItem(
                      value: 'clear',
                      child: ListTile(
                        dense: true,
                        leading: Icon(Icons.cleaning_services_outlined),
                        title: Text('Clear Chat'),
                      ),
                    ),
                    if (group != null) ...[
                      if ((widget.controller.account?.username
                                  .trim()
                                  .toLowerCase() ??
                              '') ==
                          group.effectiveAdminPeerId)
                        const PopupMenuItem(
                          value: 'delete_group_everyone',
                          child: ListTile(
                            dense: true,
                            leading: Icon(
                              Icons.delete_sweep_outlined,
                              color: Colors.red,
                            ),
                            title: Text(
                              'Delete Group for Everyone',
                              style: TextStyle(color: Colors.red),
                            ),
                          ),
                        ),
                      PopupMenuItem(
                        value: 'delete_group',
                        child: ListTile(
                          dense: true,
                          leading: const Icon(
                            Icons.delete_forever_outlined,
                            color: Colors.red,
                          ),
                          title: Text(
                            (widget.controller.account?.username
                                        .trim()
                                        .toLowerCase() ??
                                    '') ==
                                group.effectiveAdminPeerId
                                ? 'Delete Local Copy'
                                : 'Delete Group & Chat',
                            style: const TextStyle(color: Colors.red),
                          ),
                        ),
                      ),
                    ]
                    else ...[
                      const PopupMenuItem(
                        value: 'block_user',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.block, color: Colors.orange),
                          title: Text(
                            'Block User / Ignore Node',
                            style: TextStyle(color: Colors.orange),
                          ),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'delete_friend',
                        child: ListTile(
                          dense: true,
                          leading: Icon(
                            Icons.delete_forever_outlined,
                            color: Colors.red,
                          ),
                          title: Text(
                            'Delete Friend & Chat',
                            style: TextStyle(color: Colors.red),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
        if (_searchVisible)
          Material(
            color: theme.colorScheme.surfaceContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      autofocus: true,
                      onChanged: (v) async {
                        setState(() {
                          _searchQuery = v;
                          _activeMatchCursor = 0;
                          _olderDbMatchesCount = 0;
                        });
                        final trimmed = v.trim();
                        if (trimmed.isNotEmpty &&
                            widget.controller.hasMoreOlderMessages) {
                          final dbMatches = await widget.controller
                              .searchConversationMessages(
                                  _conversationKey, trimmed);
                          if (!mounted || _searchQuery.trim() != trimmed) return;
                          final loadedIds = messages.map((m) => m.id).toSet();
                          final extra = dbMatches
                              .where((m) => !loadedIds.contains(m.id))
                              .length;
                          if (extra > 0) {
                            setState(() => _olderDbMatchesCount = extra);
                          }
                        }
                      },
                      decoration: const InputDecoration(
                        hintText: 'Search messages...',
                        isDense: true,
                        prefixIcon: Icon(Icons.search, size: 18),
                      ),
                    ),
                  ),
                  if (_olderDbMatchesCount > 0 &&
                      widget.controller.hasMoreOlderMessages) ...[
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: () async {
                        await widget.controller.loadOlderMessages();
                        if (!mounted) return;
                        setState(() => _olderDbMatchesCount = 0);
                      },
                      child: Text('Load older (+$_olderDbMatchesCount)'),
                    ),
                  ],
                  if (matchedIds.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Text('${safeCursor + 1}/${matchedIds.length}'),
                    IconButton(
                      icon: const Icon(Icons.keyboard_arrow_up),
                      onPressed: () {
                        final next =
                            (safeCursor - 1 + matchedIds.length) % matchedIds.length;
                        setState(() => _activeMatchCursor = next);
                        _scrollToMessage(matchedIds[next]);
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.keyboard_arrow_down),
                      onPressed: () {
                        final next = (safeCursor + 1) % matchedIds.length;
                        setState(() => _activeMatchCursor = next);
                        _scrollToMessage(matchedIds[next]);
                      },
                    ),
                  ],
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() {
                      _searchVisible = false;
                      _searchQuery = '';
                      _olderDbMatchesCount = 0;
                      _searchCtrl.clear();
                    }),
                  ),
                ],
              ),
            ),
          ),
        if (latestPinned != null)
          Material(
            color: theme.colorScheme.primaryContainer.withValues(alpha: 0.45),
            child: InkWell(
              onTap: () => _scrollToMessage(latestPinned.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                child: Row(
                  children: [
                    Icon(
                      Icons.push_pin,
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Pinned: ${_previewForReply(latestPinned)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      iconSize: 18,
                      tooltip: 'Unpin',
                      onPressed: () => widget.controller.togglePinMessage(
                        _conversationKey,
                        latestPinned.id,
                        false,
                      ),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
            ),
          ),
        const Divider(height: 1),
        if (peer != null && !peer.isFriend)
          Material(
            color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.55),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.shield_outlined, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Message Request from @${peer.username}. Heavy media downloads stay blocked until accepted.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.tonal(
                    onPressed: () =>
                        widget.controller.acceptMessageRequest(peer.username),
                    child: const Text('Accept'),
                  ),
                  const SizedBox(width: 4),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                    onPressed: () async {
                      await widget.controller.blockMessageRequest(
                        peer.username,
                        displayName: peer.displayName,
                      );
                      widget.onBack?.call();
                    },
                    child: const Text('Block'),
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: messages.isEmpty
              ? Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: Text(
                          group != null
                              ? 'End-to-End Encrypted Group Mesh\nSend a message, voice note, poll, location, or media to ${group.groupName}'
                              : 'End-to-End Encrypted over Wi-Fi\nSend a message, voice note, location, or media to @${peer!.username}',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    if (showTypingBubble)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                        child: TypingIndicatorBubble(
                          senderLabel: typingSenderLabel,
                        ),
                      ),
                  ],
                )
              : ListView.builder(
                  controller: _scrollCtrl,
                  padding: const EdgeInsets.all(14),
                  itemCount: messages.length +
                      (widget.controller.hasMoreOlderMessages ? 1 : 0) +
                      (showTypingBubble ? 1 : 0),
                  itemBuilder: (context, index) {
                    final hasLoadHeader = widget.controller.hasMoreOlderMessages;
                    if (hasLoadHeader && index == 0) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Center(
                          child: OutlinedButton.icon(
                            onPressed: widget.controller.loadOlderMessages,
                            icon: const Icon(Icons.history, size: 18),
                            label: Text(
                              'Load older messages (${messages.length}/${widget.controller.totalActiveMessagesCount})',
                            ),
                          ),
                        ),
                      );
                    }
                    final msgIndex = hasLoadHeader ? index - 1 : index;
                    if (showTypingBubble && msgIndex == messages.length) {
                      return TypingIndicatorBubble(
                        senderLabel: typingSenderLabel,
                      );
                    }
                    final msg = messages[msgIndex];
                    return KeyedSubtree(
                      key: _keyForMessage(msg.id),
                      child: RichMessageBubble(
                        message: msg,
                        selfUsername: selfUsername,
                        showSenderName: _isGroup && !msg.isOutgoing,
                        senderTag: _isGroup && !msg.isOutgoing
                            ? widget.controller.tagForPeer(msg.senderId)
                            : null,
                        transferProgress: widget.controller.meshEngine
                            .transferProgressFor(msg.id),
                        transferInfo:
                            widget.controller.transferDetailsFor(msg.id),
                        isDownloading: _downloadingIds.contains(msg.id),
                        voiceNoteService: _voiceNoteService,
                        myLocation: _myLocation,
                        compassHeading: _compassHeading,
                        isSearchMatch: matchedIds.contains(msg.id),
                        isActiveSearchMatch: activeMatchId == msg.id,
                        onReact: (emoji) => widget.controller.sendReaction(
                          _conversationKey,
                          msg.id,
                          emoji,
                        ),
                        onPauseTransfer: () => widget.controller.pauseTransfer(
                          msg.id,
                          _conversationKey,
                        ),
                        onResumeTransfer: () => widget.controller.resumeTransfer(
                          msg.id,
                          _conversationKey,
                        ),
                        onCancelTransfer: () => widget.controller.cancelTransfer(
                          msg.id,
                          _conversationKey,
                        ),
                        onReply: () {
                          setState(() {
                            _editingMessage = null;
                            _replyingTo = msg;
                          });
                        },
                        onForward: () => _showForwardDialog(msg),
                        onDownload: () => _downloadMessageMedia(msg),
                        onEdit: () {
                          setState(() {
                            _replyingTo = null;
                            _editingMessage = msg;
                            _msgCtrl.text = msg.content;
                          });
                        },
                        onPinToggle: () => widget.controller.togglePinMessage(
                          _conversationKey,
                          msg.id,
                          !msg.isPinned,
                        ),
                        onDelete: () => _showDeleteMessageMenu(msg),
                        onShowInfo: () => showMessageInfoDialog(context, msg),
                        onVotePoll: (selected) => widget.controller.votePoll(
                          _conversationKey,
                          msg.id,
                          selected,
                        ),
                        onJumpToMessage: _scrollToMessage,
                        onOpenRadar: msg.kind == MessageKind.location
                            ? () {
                                final loc = OfflineLocationHelper.parseMetadata(
                                  msg.metadataJson,
                                  fallbackText: msg.content,
                                );
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => TacticalRadarScreen(
                                      controller: widget.controller,
                                      focusLat: loc?.lat,
                                      focusLng: loc?.lng,
                                      focusLabel: loc != null && loc.label.isNotEmpty
                                          ? '${loc.label} (@${msg.senderId})'
                                          : '@${msg.senderId}',
                                    ),
                                  ),
                                );
                              }
                            : null,
                      ),
                    );
                  },
                ),
        ),
        if (_replyingTo != null || _editingMessage != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              border: Border(
                left: BorderSide(color: theme.colorScheme.primary, width: 4),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  _editingMessage != null ? Icons.edit : Icons.reply,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _editingMessage != null
                            ? 'Editing message'
                            : 'Replying to @${_replyingTo!.senderId}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        _editingMessage != null
                            ? _editingMessage!.content
                            : _previewForReply(_replyingTo!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () {
                    setState(() {
                      _replyingTo = null;
                      if (_editingMessage != null) {
                        _editingMessage = null;
                        _msgCtrl.clear();
                      }
                    });
                  },
                ),
              ],
            ),
          ),
        const Divider(height: 1),
        SafeArea(
          top: false,
          child: AnimatedBuilder(
            animation: _voiceNoteService,
            builder: (context, _) {
              final recording = _voiceNoteService.isRecording;
              final secs = (_voiceNoteService.recordDurationMs / 1000).floor();
              final mm = (secs ~/ 60).toString();
              final ss = (secs % 60).toString().padLeft(2, '0');

              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Row(
                  children: [
                    if (!recording)
                      IconButton(
                        tooltip: 'Attach Photo, Video, File, Location or Poll',
                        icon: const Icon(Icons.add_circle_outline),
                        onPressed: _openAttachmentSheet,
                      ),
                    if (recording)
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: _dragCancellingVoice
                                ? theme.colorScheme.errorContainer
                                : theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.fiber_manual_record,
                                color: Colors.red,
                                size: 14,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '$mm:$ss',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _dragCancellingVoice
                                      ? 'Release to cancel'
                                      : 'Recording voice note... (slide left to cancel)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Cancel recording',
                                onPressed: _voiceNoteService.cancelRecording,
                                icon: const Icon(Icons.delete_outline, size: 18),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      Expanded(
                        child: TextField(
                          controller: _msgCtrl,
                          minLines: 1,
                          maxLines: 4,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _sendOrSaveEdit(),
                          decoration: const InputDecoration(
                            hintText: 'Encrypted Wi-Fi message...',
                            isDense: true,
                          ),
                        ),
                      ),
                    const SizedBox(width: 6),
                    if (_hasTypedText || _editingMessage != null)
                      IconButton.filled(
                        tooltip: _editingMessage != null ? 'Save Edit' : 'Send',
                        icon: Icon(
                          _editingMessage != null ? Icons.check : Icons.send,
                        ),
                        onPressed: _sendOrSaveEdit,
                      )
                    else if (recording)
                      IconButton.filled(
                        tooltip: 'Send Voice Note',
                        style: IconButton.styleFrom(
                          backgroundColor: AppTheme.meshAccentMint,
                        ),
                        icon: const Icon(Icons.send),
                        onPressed: _finishVoiceRecordingAndSend,
                      )
                    else
                      GestureDetector(
                        onLongPressStart: (_) async {
                          _dragCancellingVoice = false;
                          final ok = await _voiceNoteService.startRecording();
                          if (!ok && mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Microphone permission required for voice notes.',
                                ),
                              ),
                            );
                          }
                        },
                        onLongPressMoveUpdate: (d) {
                          final cancel = d.offsetFromOrigin.dx < -60;
                          if (cancel != _dragCancellingVoice) {
                            setState(() => _dragCancellingVoice = cancel);
                          }
                        },
                        onLongPressEnd: (_) async {
                          if (_dragCancellingVoice) {
                            _dragCancellingVoice = false;
                            await _voiceNoteService.cancelRecording();
                          } else {
                            await _finishVoiceRecordingAndSend();
                          }
                        },
                        child: IconButton.filledTonal(
                          tooltip:
                              'Hold to record voice message (tap on desktop to start/stop)',
                          icon: const Icon(Icons.mic),
                          onPressed: () async {
                            final ok = await _voiceNoteService.startRecording();
                            if (!ok && mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Microphone permission required for voice notes.',
                                  ),
                                ),
                              );
                            }
                          },
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  void _sendOrSaveEdit() {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty) return;

    if (_editingMessage != null) {
      final target = _editingMessage!;
      setState(() {
        _editingMessage = null;
        _msgCtrl.clear();
      });
      unawaited(widget.controller.editMessage(_conversationKey, target.id, text));
      return;
    }

    final reply = _replyingTo;
    setState(() => _replyingTo = null);
    _msgCtrl.clear();
    _typingIdleTimer?.cancel();
    _lastTypingSentAt = null;
    unawaited(widget.controller.sendTyping(_conversationKey, false));

    if (_isGroup) {
      widget.controller.meshEngine.sendGroupTextMessage(
        widget.group!,
        text,
        replyToId: reply?.id,
        replyToSender: reply?.senderId,
        replyToPreview: reply != null ? _previewForReply(reply) : null,
      );
    } else {
      widget.controller.meshEngine.sendTextMessage(
        widget.peer!.username,
        text,
        replyToId: reply?.id,
        replyToSender: reply?.senderId,
        replyToPreview: reply != null ? _previewForReply(reply) : null,
      );
    }
    unawaited(widget.controller.playSendPopSound());
  }
}
