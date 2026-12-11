import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../models/mesh_models.dart';
import '../../state/app_controller.dart';
import '../widgets/user_avatar.dart';
import '../widgets/video_bubble_player.dart';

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
  final _picker = ImagePicker();

  bool get _isGroup => widget.group != null;

  @override
  void dispose() {
    _msgCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAndSendPhoto() async {
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    if (_isGroup) {
      await widget.controller.meshEngine.sendGroupImageMessage(
        widget.group!,
        picked.path,
      );
    } else {
      await widget.controller.meshEngine.sendImageMessage(
        widget.peer!.username,
        picked.path,
      );
    }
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

    final err = _isGroup
        ? await widget.controller.meshEngine.sendGroupVideoMessage(
            widget.group!,
            path,
          )
        : await widget.controller.meshEngine.sendVideoMessage(
            widget.peer!.username,
            path,
          );
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(err)),
      );
    }
  }

  Future<void> _showDeleteMessageMenu(ChatMessage message) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Message?'),
        content: Text(
          message.kind == MessageKind.text
              ? '"${message.content}"'
              : 'Remove this ${message.kind.name} attachment?',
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
          if (!_isGroup)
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
      peerUsername: _isGroup ? widget.group!.peerKey : widget.peer!.username,
      messageId: message.id,
      forEveryone: !_isGroup && choice == 'everyone',
    );
  }

  Future<void> _showAddMembersDialog(MeshGroup group) async {
    final existing = group.members.map((e) => e.toLowerCase()).toSet();
    final selfUser =
        widget.controller.account?.username.toLowerCase() ?? '';
    final candidates = <String, String>{};
    for (final p in widget.controller.peers) {
      final u = p.username.toLowerCase();
      if (u != selfUser && !existing.contains(u)) {
        candidates[u] = p.displayName;
      }
    }
    for (final d in widget.controller.meshEngine.discoveredPeers) {
      final u = d.username.toLowerCase();
      if (u != selfUser && !u.startsWith('ble_') && !existing.contains(u)) {
        candidates.putIfAbsent(u, () => d.displayName);
      }
    }

    if (candidates.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('All known friends are already in this group.'),
        ),
      );
      return;
    }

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
              child: ListView(
                shrinkWrap: true,
                children: candidates.entries.map((e) {
                  return CheckboxListTile(
                    dense: true,
                    value: selected.contains(e.key),
                    title: Text(e.value),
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
                }).toList(),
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
    if (_isGroup) {
      final group = widget.group!;
      if (action == 'add_members') {
        await _showAddMembersDialog(group);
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
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final messages = widget.controller.activeMessages;
    final peer = widget.peer;
    final group = widget.group;

    return Column(
      children: [
        Material(
          color: theme.colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                      Text(
                        group != null ? group.groupName : peer!.displayName,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        group != null
                            ? '${group.members.length} members • @${group.members.take(4).join(", @")}${group.members.length > 4 ? "…" : ""}'
                            : peer!.reachability == PeerReachability.directWifi
                                ? '@${peer.username} • Online (Wi-Fi Direct)'
                                : peer.reachability == PeerReachability.meshRelay
                                    ? '@${peer.username} • ${peer.hopCount} hops${peer.viaPeerName != null && peer.viaPeerName!.isNotEmpty ? " • via ${peer.viaPeerName}" : ""}'
                                    : '@${peer.username} • Offline (Queued on send)',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (peer != null)
                  IconButton(
                    tooltip: 'Wi-Fi Voice Call',
                    icon: const Icon(Icons.call),
                    onPressed: (peer.isActiveOnline ||
                            peer.effectiveWifiIp != null)
                        ? () => widget.controller.meshEngine.startVoiceCall(peer)
                        : null,
                  ),
                PopupMenuButton<String>(
                  tooltip: 'Chat Options',
                  icon: const Icon(Icons.more_vert),
                  onSelected: _handleChatMenu,
                  itemBuilder: (context) => [
                    if (group != null)
                      const PopupMenuItem(
                        value: 'add_members',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.person_add_outlined),
                          title: Text('Add Friends to Group'),
                        ),
                      ),
                    const PopupMenuItem(
                      value: 'clear',
                      child: ListTile(
                        dense: true,
                        leading: Icon(Icons.cleaning_services_outlined),
                        title: Text('Clear Chat'),
                      ),
                    ),
                    if (group != null)
                      const PopupMenuItem(
                        value: 'delete_group',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.delete_forever_outlined, color: Colors.red),
                          title: Text(
                            'Delete Group & Chat',
                            style: TextStyle(color: Colors.red),
                          ),
                        ),
                      )
                    else
                      const PopupMenuItem(
                        value: 'delete_friend',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.delete_forever_outlined, color: Colors.red),
                          title: Text(
                            'Delete Friend & Chat',
                            style: TextStyle(color: Colors.red),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: messages.isEmpty
              ? Center(
                  child: Text(
                    group != null
                        ? 'End-to-End Encrypted Group Mesh\nSend a message, photo, or video to ${group.groupName}'
                        : 'End-to-End Encrypted over Wi-Fi\nSend a message, photo, or video to @${peer!.username}',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final msg = messages[index];
                    return _MessageBubble(
                      message: msg,
                      showSenderName: _isGroup && !msg.isOutgoing,
                      transferProgress: widget.controller.meshEngine
                          .transferProgressFor(msg.id),
                      onDeleteRequested: () => _showDeleteMessageMenu(msg),
                    );
                  },
                ),
        ),
        const Divider(height: 1),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Send Compressed Offline Photo',
                  icon: const Icon(Icons.photo_outlined),
                  onPressed: _pickAndSendPhoto,
                ),
                IconButton(
                  tooltip: 'Share Offline Video (.mp4)',
                  icon: const Icon(Icons.videocam_outlined),
                  onPressed: _pickAndSendVideo,
                ),
                Expanded(
                  child: TextField(
                    controller: _msgCtrl,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendText(),
                    decoration: const InputDecoration(
                      hintText: 'Encrypted Wi-Fi message...',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  icon: const Icon(Icons.send),
                  onPressed: _sendText,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _sendText() {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty) return;
    _msgCtrl.clear();
    if (_isGroup) {
      widget.controller.meshEngine.sendGroupTextMessage(widget.group!, text);
    } else {
      widget.controller.meshEngine.sendTextMessage(widget.peer!.username, text);
    }
  }
}

class _MessageBubble extends StatelessWidget {
  final ChatMessage message;
  final bool showSenderName;
  final double? transferProgress;
  final VoidCallback onDeleteRequested;

  const _MessageBubble({
    required this.message,
    this.showSenderName = false,
    required this.transferProgress,
    required this.onDeleteRequested,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isMe = message.isOutgoing;
    final bg = isMe
        ? theme.colorScheme.primary
        : theme.colorScheme.surfaceContainerHighest;
    final fg = isMe
        ? theme.colorScheme.onPrimary
        : theme.colorScheme.onSurface;
    final timeStr = DateFormat('HH:mm').format(
      DateTime.fromMillisecondsSinceEpoch(message.timestamp),
    );

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onDeleteRequested,
        onSecondaryTapDown: (_) => onDeleteRequested(),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          constraints: const BoxConstraints(maxWidth: 340),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(isMe ? 16 : 4),
              bottomRight: Radius.circular(isMe ? 4 : 16),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (showSenderName)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '@${message.senderId}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ),
              if (message.kind == MessageKind.image &&
                  message.mediaLocalPath != null &&
                  File(message.mediaLocalPath!).existsSync())
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.file(
                      File(message.mediaLocalPath!),
                      width: 240,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              if (message.kind == MessageKind.video)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: VideoBubblePlayer(
                    videoPath: message.mediaLocalPath,
                    fileName: message.content,
                    transferProgress: transferProgress,
                    isOutgoing: isMe,
                    foregroundColor: fg,
                  ),
                ),
              if (message.kind == MessageKind.text ||
                  (message.kind == MessageKind.image &&
                      message.mediaLocalPath == null))
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(message.content, style: TextStyle(color: fg)),
                ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (message.hopCount > 1)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text(
                        message.viaPath.isNotEmpty
                            ? '${message.hopCount} hops'
                            : '${message.hopCount} hops',
                        style: TextStyle(
                          fontSize: 10,
                          color: fg.withValues(alpha: 0.75),
                        ),
                      ),
                    ),
                  Text(
                    timeStr,
                    style: TextStyle(
                      fontSize: 10,
                      color: fg.withValues(alpha: 0.75),
                    ),
                  ),
                  if (isMe) ...[
                    const SizedBox(width: 4),
                    Icon(
                      message.status == DeliveryStatus.delivered
                          ? Icons.done_all
                          : message.status == DeliveryStatus.sent
                              ? Icons.done
                              : Icons.schedule,
                      size: 14,
                      color: message.status == DeliveryStatus.delivered
                          ? Colors.lightGreenAccent
                          : fg.withValues(alpha: 0.8),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
