import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/location/offline_location_helper.dart';
import '../../models/mesh_models.dart';
import '../../network/platform_bridge.dart';
import '../../services/media_download_service.dart';
import '../../services/voice_note_service.dart';
import 'video_bubble_player.dart';

const List<String> kQuickReactions = ['❤️', '😂', '😮', '😢', '🙏', '👍'];

class RichMessageBubble extends StatelessWidget {
  final ChatMessage message;
  final String selfUsername;
  final bool showSenderName;
  final String? senderTag;
  final double? transferProgress;
  final TransferProgressInfo? transferInfo;
  final bool isDownloading;
  final VoiceNoteService voiceNoteService;
  final Map<String, double>? myLocation;
  final double? compassHeading;
  final bool isSearchMatch;
  final bool isActiveSearchMatch;

  final void Function(String emoji) onReact;
  final VoidCallback onReply;
  final VoidCallback onForward;
  final VoidCallback onDownload;
  final VoidCallback onEdit;
  final VoidCallback onPinToggle;
  final VoidCallback onDelete;
  final VoidCallback onShowInfo;
  final void Function(List<int> selectedIndices) onVotePoll;
  final void Function(String targetMessageId)? onJumpToMessage;
  final VoidCallback? onOpenRadar;
  final VoidCallback? onPauseTransfer;
  final VoidCallback? onResumeTransfer;
  final VoidCallback? onCancelTransfer;

  const RichMessageBubble({
    super.key,
    required this.message,
    required this.selfUsername,
    required this.showSenderName,
    this.senderTag,
    required this.transferProgress,
    this.transferInfo,
    required this.isDownloading,
    required this.voiceNoteService,
    required this.myLocation,
    required this.compassHeading,
    this.isSearchMatch = false,
    this.isActiveSearchMatch = false,
    required this.onReact,
    required this.onReply,
    required this.onForward,
    required this.onDownload,
    required this.onEdit,
    required this.onPinToggle,
    required this.onDelete,
    required this.onShowInfo,
    required this.onVotePoll,
    this.onJumpToMessage,
    this.onOpenRadar,
    this.onPauseTransfer,
    this.onResumeTransfer,
    this.onCancelTransfer,
  });

  bool get _hasDownloadableFile =>
      !message.isDeleted &&
      (message.kind == MessageKind.image ||
          message.kind == MessageKind.video ||
          message.kind == MessageKind.audio ||
          message.kind == MessageKind.file) &&
      message.mediaLocalPath != null &&
      message.mediaLocalPath!.isNotEmpty &&
      File(message.mediaLocalPath!).existsSync();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isMe = message.isOutgoing;
    final bg = message.isDeleted
        ? theme.colorScheme.surfaceContainerHigh
        : isMe
            ? theme.colorScheme.primary
            : theme.colorScheme.surfaceContainerHighest;
    final fg = message.isDeleted
        ? theme.colorScheme.onSurfaceVariant
        : isMe
            ? theme.colorScheme.onPrimary
            : theme.colorScheme.onSurface;
    final timeStr = DateFormat('HH:mm').format(
      DateTime.fromMillisecondsSinceEpoch(message.timestamp),
    );

    final reactionCounts = <String, int>{};
    for (final e in message.reactions.values) {
      if (e.isNotEmpty) {
        reactionCounts[e] = (reactionCounts[e] ?? 0) + 1;
      }
    }
    final myReaction = message.reactions[selfUsername.toLowerCase()];

    final threeDotButton = IconButton(
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      visualDensity: VisualDensity.compact,
      iconSize: 18,
      tooltip: 'Message options',
      onPressed: () => _openActionSheet(context),
      icon: Icon(
        Icons.more_vert,
        color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.78),
      ),
    );

    final bubble = GestureDetector(
      onLongPress: () => _openActionSheet(context),
      onSecondaryTapDown: (_) => _openActionSheet(context),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        margin: const EdgeInsets.only(top: 4, bottom: 2),
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
        constraints: const BoxConstraints(maxWidth: 332),
        decoration: BoxDecoration(
          color: bg,
          border: isActiveSearchMatch
              ? Border.all(color: Colors.amber, width: 2.2)
              : isSearchMatch
                  ? Border.all(
                      color: Colors.amber.withValues(alpha: 0.6),
                      width: 1.4,
                    )
                  : null,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isMe ? 16 : 4),
            bottomRight: Radius.circular(isMe ? 4 : 16),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showSenderName && !message.isDeleted)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  senderTag != null && senderTag!.isNotEmpty
                      ? '@${message.senderId} #$senderTag'
                      : '@${message.senderId}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isMe ? fg : theme.colorScheme.primary,
                  ),
                ),
              ),
            if (!message.isDeleted &&
                message.replyToPreview != null &&
                message.replyToPreview!.isNotEmpty)
              _ReplyQuoteBox(
                sender: message.replyToSender ?? '',
                preview: message.replyToPreview!,
                fg: fg,
                onTap: message.replyToId != null && onJumpToMessage != null
                    ? () => onJumpToMessage!(message.replyToId!)
                    : null,
              ),
            if (message.isDeleted)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  message.content,
                  style: TextStyle(
                    color: fg,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              )
            else ...[
              _buildKindBody(context, theme, fg, isMe),
            ],
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 5,
                children: [
                  if (message.isPinned && !message.isDeleted)
                    Icon(
                      Icons.push_pin,
                      size: 11,
                      color: fg.withValues(alpha: 0.8),
                    ),
                  if (message.isEdited && !message.isDeleted)
                    Text(
                      '(edited)',
                      style: TextStyle(
                        fontSize: 10,
                        fontStyle: FontStyle.italic,
                        color: fg.withValues(alpha: 0.75),
                      ),
                    ),
                  if (message.hopCount > 1)
                    Text(
                      '${message.hopCount} hops',
                      style: TextStyle(
                        fontSize: 10,
                        color: fg.withValues(alpha: 0.75),
                      ),
                    ),
                  Text(
                    timeStr,
                    style: TextStyle(
                      fontSize: 10,
                      color: fg.withValues(alpha: 0.75),
                    ),
                  ),
                  if (isMe) _buildStatusTick(fg),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment:
            isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (isMe) ...[
                threeDotButton,
                const SizedBox(width: 2),
              ],
              Flexible(child: bubble),
              if (!isMe) ...[
                const SizedBox(width: 2),
                threeDotButton,
              ],
            ],
          ),
          if (reactionCounts.isNotEmpty && !message.isDeleted)
            Padding(
              padding: EdgeInsets.only(
                bottom: 4,
                left: isMe ? 0 : 4,
                right: isMe ? 4 : 0,
              ),
              child: Wrap(
                spacing: 4,
                children: reactionCounts.entries.map((e) {
                  final mine = myReaction == e.key;
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => onReact(e.key),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: mine
                            ? theme.colorScheme.primaryContainer
                            : theme.colorScheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
                        border: mine
                            ? Border.all(
                                color: theme.colorScheme.primary,
                                width: 1,
                              )
                            : null,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _NativeEmojiText(emoji: e.key, fontSize: 14),
                          if (e.value > 1) ...[
                            const SizedBox(width: 4),
                            Text(
                              '${e.value}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStatusTick(Color fg) {
    return switch (message.status) {
      DeliveryStatus.read => const Icon(
          Icons.done_all,
          size: 15,
          color: Color(0xFF4FC3F7),
        ),
      DeliveryStatus.delivered => Icon(
          Icons.done_all,
          size: 15,
          color: fg.withValues(alpha: 0.85),
        ),
      DeliveryStatus.sent => Icon(
          Icons.done,
          size: 15,
          color: fg.withValues(alpha: 0.85),
        ),
      DeliveryStatus.pending => Icon(
          Icons.schedule,
          size: 13,
          color: fg.withValues(alpha: 0.75),
        ),
    };
  }

  Widget _buildKindBody(
    BuildContext context,
    ThemeData theme,
    Color fg,
    bool isMe,
  ) {
    switch (message.kind) {
      case MessageKind.image:
        final path = message.mediaLocalPath;
        final exists = path != null && File(path).existsSync();
        if (!exists) {
          return Text(message.content, style: TextStyle(color: fg));
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: () => _showImagePreview(context, path),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.file(
                  File(path),
                  width: 240,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(height: 6),
            _DownloadFooterRow(
              message: message,
              isDownloading: isDownloading,
              fg: fg,
              onDownload: onDownload,
            ),
          ],
        );

      case MessageKind.video:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            VideoBubblePlayer(
              videoPath: message.mediaLocalPath,
              fileName: message.content,
              transferProgress: transferProgress,
              isOutgoing: isMe,
              foregroundColor: fg,
            ),
            _LiveTransferControlsRow(
              message: message,
              transferInfo: transferInfo,
              transferProgress: transferProgress,
              fg: fg,
              onPause: onPauseTransfer,
              onResume: onResumeTransfer,
              onCancel: onCancelTransfer,
            ),
            if (_hasDownloadableFile) ...[
              const SizedBox(height: 6),
              _DownloadFooterRow(
                message: message,
                isDownloading: isDownloading,
                fg: fg,
                onDownload: onDownload,
              ),
            ],
          ],
        );

      case MessageKind.audio:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _VoiceNoteBubble(
              message: message,
              voiceNoteService: voiceNoteService,
              fg: fg,
              isMe: isMe,
            ),
            if (_hasDownloadableFile) ...[
              const SizedBox(height: 4),
              _DownloadFooterRow(
                message: message,
                isDownloading: isDownloading,
                fg: fg,
                onDownload: onDownload,
              ),
            ],
          ],
        );

      case MessageKind.file:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _FileAttachmentBubble(
              message: message,
              transferProgress: transferProgress,
              isDownloading: isDownloading,
              fg: fg,
              onDownload: onDownload,
            ),
            _LiveTransferControlsRow(
              message: message,
              transferInfo: transferInfo,
              transferProgress: transferProgress,
              fg: fg,
              onPause: onPauseTransfer,
              onResume: onResumeTransfer,
              onCancel: onCancelTransfer,
            ),
          ],
        );

      case MessageKind.location:
        return _LocationBubble(
          message: message,
          myLocation: myLocation,
          compassHeading: compassHeading,
          fg: fg,
          onOpenRadar: onOpenRadar,
        );

      case MessageKind.poll:
        return _PollBubble(
          message: message,
          selfUsername: selfUsername,
          fg: fg,
          onVote: onVotePoll,
        );

      case MessageKind.text:
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: SelectableText(
            message.content,
            style: TextStyle(color: fg, fontSize: 14.5),
          ),
        );
    }
  }

  void _showImagePreview(BuildContext context, String path) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            InteractiveViewer(
              child: Center(child: Image.file(File(path))),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: Row(
                children: [
                  IconButton.filled(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      onDownload();
                    },
                    icon: const Icon(Icons.download),
                    tooltip: 'Save to Gallery',
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close),
                    tooltip: 'Close',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openActionSheet(BuildContext context) async {
    final canEdit = message.isOutgoing &&
        !message.isDeleted &&
        message.kind == MessageKind.text;

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!message.isDeleted)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: kQuickReactions.map((emoji) {
                    final selected =
                        message.reactions[selfUsername.toLowerCase()] == emoji;
                    return InkWell(
                      borderRadius: BorderRadius.circular(24),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        onReact(emoji);
                      },
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: selected
                              ? Theme.of(ctx).colorScheme.primaryContainer
                              : Theme.of(ctx).colorScheme.surfaceContainerHighest,
                        ),
                        child: _NativeEmojiText(emoji: emoji, fontSize: 22),
                      ),
                    );
                  }).toList(),
                ),
              ),
            if (!message.isDeleted)
              ListTile(
                leading: const Icon(Icons.reply),
                title: const Text('Reply'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onReply();
                },
              ),
            if (!message.isDeleted)
              ListTile(
                leading: const Icon(Icons.forward),
                title: const Text('Forward'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onForward();
                },
              ),
            if (!message.isDeleted &&
                (message.kind == MessageKind.text ||
                    message.kind == MessageKind.location))
              ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('Copy'),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: message.content));
                  Navigator.of(ctx).pop();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Copied to clipboard')),
                  );
                },
              ),
            if (_hasDownloadableFile)
              ListTile(
                leading: Icon(
                  message.isDownloaded
                      ? Icons.check_circle_outline
                      : Icons.download_outlined,
                ),
                title: Text(
                  message.isDownloaded
                      ? 'Save Again to Device'
                      : 'Download / Save to Device',
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onDownload();
                },
              ),
            if (canEdit)
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit Message'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onEdit();
                },
              ),
            if (!message.isDeleted)
              ListTile(
                leading: Icon(
                  message.isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                ),
                title: Text(message.isPinned ? 'Unpin Message' : 'Pin Message'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onPinToggle();
                },
              ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Message Info'),
              onTap: () {
                Navigator.of(ctx).pop();
                onShowInfo();
              },
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline,
                color: Theme.of(ctx).colorScheme.error,
              ),
              title: Text(
                'Delete',
                style: TextStyle(color: Theme.of(ctx).colorScheme.error),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                onDelete();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ReplyQuoteBox extends StatelessWidget {
  final String sender;
  final String preview;
  final Color fg;
  final VoidCallback? onTap;

  const _ReplyQuoteBox({
    required this.sender,
    required this.preview,
    required this.fg,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: fg.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border(left: BorderSide(color: fg.withValues(alpha: 0.8), width: 3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (sender.isNotEmpty)
              Text(
                '@$sender',
                style: TextStyle(
                  color: fg,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            Text(
              preview,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg.withValues(alpha: 0.85),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadFooterRow extends StatelessWidget {
  final ChatMessage message;
  final bool isDownloading;
  final Color fg;
  final VoidCallback onDownload;

  const _DownloadFooterRow({
    required this.message,
    required this.isDownloading,
    required this.fg,
    required this.onDownload,
  });

  @override
  Widget build(BuildContext context) {
    final sizeBytes = message.fileSizeBytes > 0
        ? message.fileSizeBytes
        : (message.mediaLocalPath != null &&
                File(message.mediaLocalPath!).existsSync()
            ? File(message.mediaLocalPath!).lengthSync()
            : 0);
    final sizeLabel = sizeBytes > 0 ? MediaDownloadService.formatBytes(sizeBytes) : '';

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sizeLabel.isNotEmpty)
          Text(
            sizeLabel,
            style: TextStyle(
              color: fg.withValues(alpha: 0.78),
              fontSize: 11,
            ),
          ),
        if (sizeLabel.isNotEmpty) const SizedBox(width: 8),
        if (isDownloading)
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: fg,
            ),
          )
        else
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onDownload,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: message.isDownloaded
                    ? Colors.green.withValues(alpha: 0.2)
                    : fg.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    message.isDownloaded
                        ? Icons.check_circle
                        : Icons.download_rounded,
                    size: 14,
                    color: message.isDownloaded ? Colors.lightGreenAccent : fg,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    message.isDownloaded ? 'Downloaded' : 'Save',
                    style: TextStyle(
                      color: message.isDownloaded ? Colors.lightGreenAccent : fg,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _FileAttachmentBubble extends StatelessWidget {
  final ChatMessage message;
  final double? transferProgress;
  final bool isDownloading;
  final Color fg;
  final VoidCallback onDownload;

  const _FileAttachmentBubble({
    required this.message,
    required this.transferProgress,
    required this.isDownloading,
    required this.fg,
    required this.onDownload,
  });

  @override
  Widget build(BuildContext context) {
    final path = message.mediaLocalPath;
    final exists = path != null && File(path).existsSync();
    final lower = message.content.toLowerCase();
    final icon = lower.endsWith('.pdf')
        ? Icons.picture_as_pdf
        : (lower.endsWith('.zip') || lower.endsWith('.rar'))
            ? Icons.folder_zip
            : lower.endsWith('.apk')
                ? Icons.android
                : Icons.insert_drive_file;

    return Container(
      width: 248,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: fg.withValues(alpha: 0.18),
                child: Icon(icon, color: fg, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message.content,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    if (message.fileSizeBytes > 0)
                      Text(
                        MediaDownloadService.formatBytes(message.fileSizeBytes),
                        style: TextStyle(
                          color: fg.withValues(alpha: 0.72),
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (transferProgress != null) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: transferProgress),
          ] else if (exists) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: fg,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => MediaDownloadService.openSaved(path),
                  icon: const Icon(Icons.open_in_new, size: 15),
                  label: const Text('Open'),
                ),
                const Spacer(),
                _DownloadFooterRow(
                  message: message,
                  isDownloading: isDownloading,
                  fg: fg,
                  onDownload: onDownload,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LiveTransferControlsRow extends StatelessWidget {
  final ChatMessage message;
  final TransferProgressInfo? transferInfo;
  final double? transferProgress;
  final Color fg;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onCancel;

  const _LiveTransferControlsRow({
    required this.message,
    required this.transferInfo,
    required this.transferProgress,
    required this.fg,
    this.onPause,
    this.onResume,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final info = transferInfo;
    final rawPath = info?.partialFilePath ?? message.mediaLocalPath ?? '';
    final fileNameLower = rawPath.split(Platform.pathSeparator).last.toLowerCase();
    final isPartialOnDisk = rawPath.isNotEmpty &&
        (fileNameLower.startsWith('partial_') || fileNameLower.endsWith('.part')) &&
        File(rawPath).existsSync();
    final partialLen = isPartialOnDisk ? File(rawPath).lengthSync() : 0;

    final showActiveTransfer =
        info != null && !info.isCancelled && (transferProgress != null || info.isPaused);
    if (!showActiveTransfer && !(isPartialOnDisk && partialLen > 0 && !message.isOutgoing)) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: SizedBox(
        width: 248,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showActiveTransfer) ...[
              LinearProgressIndicator(
                value: info.progress > 0 ? info.progress : null,
                backgroundColor: fg.withValues(alpha: 0.18),
                color: info.isPaused ? Colors.amber : Colors.lightGreenAccent,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${info.percentLabel} • ${MediaDownloadService.formatBytes(info.transferredBytes)} / ${MediaDownloadService.formatBytes(info.totalBytes)} • ${info.speedLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg.withValues(alpha: 0.9),
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (info.isPaused && onResume != null)
                    IconButton(
                      tooltip: 'Resume transfer',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      iconSize: 18,
                      color: fg,
                      onPressed: onResume,
                      icon: const Icon(Icons.play_circle_outline),
                    )
                  else if (!info.isPaused && onPause != null)
                    IconButton(
                      tooltip: 'Pause transfer',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      iconSize: 18,
                      color: fg,
                      onPressed: onPause,
                      icon: const Icon(Icons.pause_circle_outline),
                    ),
                  if (onCancel != null)
                    IconButton(
                      tooltip: 'Cancel transfer',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      iconSize: 18,
                      color: Colors.redAccent.shade100,
                      onPressed: onCancel,
                      icon: const Icon(Icons.close_rounded),
                    ),
                ],
              ),
            ],
            if (!message.isOutgoing && isPartialOnDisk && partialLen > 0) ...[
              const SizedBox(height: 4),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
                onPressed: () => MediaDownloadService.openSaved(rawPath),
                icon: const Icon(Icons.play_circle_outline, size: 16),
                label: Text(
                  'Play / Open Received Part (${MediaDownloadService.formatBytes(partialLen)})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _VoiceNoteBubble extends StatelessWidget {
  final ChatMessage message;
  final VoiceNoteService voiceNoteService;
  final Color fg;
  final bool isMe;

  const _VoiceNoteBubble({
    required this.message,
    required this.voiceNoteService,
    required this.fg,
    required this.isMe,
  });

  @override
  Widget build(BuildContext context) {
    final path = message.mediaLocalPath ?? '';
    final exists = path.isNotEmpty && File(path).existsSync();
    final meta = message.metadataMap;
    final storedDurationMs = (meta['durationMs'] as num?)?.toInt() ?? 0;
    final rawWave = (meta['waveform'] as List<dynamic>?)
            ?.whereType<num>()
            .map((e) => (e.toDouble() / 100.0).clamp(0.15, 1.0))
            .toList() ??
        const <double>[0.3, 0.7, 0.5, 0.9, 0.4, 0.8, 0.6, 0.4, 0.7, 0.5, 0.8, 0.3];

    return AnimatedBuilder(
      animation: voiceNoteService,
      builder: (context, _) {
        final isActive = voiceNoteService.playingMessageId == message.id;
        final isPlaying = isActive && voiceNoteService.isPlaying;
        final ratio = isActive ? voiceNoteService.playbackProgress : 0.0;
        final displayMs = isActive && voiceNoteService.playbackTotalMs > 0
            ? (isPlaying
                ? voiceNoteService.playbackPositionMs
                : voiceNoteService.playbackTotalMs)
            : storedDurationMs;
        final secs = (displayMs / 1000).round();
        final mm = (secs ~/ 60).toString();
        final ss = (secs % 60).toString().padLeft(2, '0');

        return SizedBox(
          width: 245,
          child: Row(
            children: [
              IconButton.filledTonal(
                onPressed: exists
                    ? () => voiceNoteService.togglePlay(
                          messageId: message.id,
                          filePath: path,
                        )
                    : null,
                icon: Icon(isPlaying ? Icons.pause : Icons.play_arrow),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTapDown: (d) {
                        if (!isActive) return;
                        final w = 135.0;
                        voiceNoteService.seekToRatio(
                          (d.localPosition.dx / w).clamp(0.0, 0.99),
                        );
                      },
                      child: SizedBox(
                        height: 24,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: List.generate(rawWave.length.clamp(8, 22), (i) {
                            final barVal = rawWave[i % rawWave.length];
                            final barPos = i / rawWave.length.clamp(8, 22);
                            final played = barPos <= ratio;
                            return Container(
                              width: 3,
                              height: 6 + barVal * 16,
                              decoration: BoxDecoration(
                                color: played
                                    ? fg
                                    : fg.withValues(alpha: 0.35),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            );
                          }),
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$mm:$ss',
                      style: TextStyle(
                        color: fg.withValues(alpha: 0.8),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: voiceNoteService.cycleSpeed,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: fg.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${voiceNoteService.playbackSpeed == 1.0 ? "1" : voiceNoteService.playbackSpeed}x',
                    style: TextStyle(
                      color: fg,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LocationBubble extends StatelessWidget {
  final ChatMessage message;
  final Map<String, double>? myLocation;
  final double? compassHeading;
  final Color fg;
  final VoidCallback? onOpenRadar;

  const _LocationBubble({
    required this.message,
    required this.myLocation,
    required this.compassHeading,
    required this.fg,
    this.onOpenRadar,
  });

  @override
  Widget build(BuildContext context) {
    final loc = OfflineLocationHelper.parseMetadata(
      message.metadataJson,
      fallbackText: message.content,
    );
    if (loc == null) {
      return Text(message.content, style: TextStyle(color: fg));
    }

    String? distanceText;
    double? bearingDeg;
    if (myLocation != null) {
      final myLat = myLocation!['lat'];
      final myLng = myLocation!['lng'];
      if (OfflineLocationHelper.isValidCoordinate(myLat, myLng) &&
          OfflineLocationHelper.isValidCoordinate(loc.lat, loc.lng)) {
        final dist = OfflineLocationHelper.distanceMeters(
          myLat!,
          myLng!,
          loc.lat,
          loc.lng,
        );
        distanceText = OfflineLocationHelper.formatDistance(dist);
        bearingDeg = OfflineLocationHelper.initialBearingDegrees(
          myLat,
          myLng,
          loc.lat,
          loc.lng,
        );
      }
    }

    final hasLiveCompass = Platform.isAndroid && compassHeading != null;
    final relativeAngleDeg = bearingDeg != null
        ? (hasLiveCompass
            ? ((bearingDeg - compassHeading! + 360.0) % 360.0)
            : bearingDeg)
        : null;

    return Container(
      width: 274,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onOpenRadar,
            child: Row(
              children: [
                SizedBox(
                  width: 56,
                  height: 56,
                  child: CustomPaint(
                    painter: _TacticalMiniCompassDialPainter(
                      fg: fg,
                      targetRelativeDeg: relativeAngleDeg,
                      northAngleDeg: hasLiveCompass ? -compassHeading! : 0.0,
                      hasTarget: bearingDeg != null,
                    ),
                    child: bearingDeg == null
                        ? Center(
                            child: Icon(
                              Icons.location_on,
                              color: fg,
                              size: 22,
                            ),
                          )
                        : null,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        loc.label.isNotEmpty ? loc.label : 'Offline GPS Location',
                        style: TextStyle(
                          color: fg,
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                      Text(
                        '${loc.lat.toStringAsFixed(5)}, ${loc.lng.toStringAsFixed(5)}',
                        style: TextStyle(
                          color: fg.withValues(alpha: 0.8),
                          fontSize: 11.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      if (distanceText != null && bearingDeg != null)
                        Text(
                          '${OfflineLocationHelper.cardinalDirectionBilingual(bearingDeg)} • ${bearingDeg.round()}° • $distanceText away',
                          style: TextStyle(
                            color: fg,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        )
                      else
                        Text(
                          Platform.isAndroid
                              ? 'Acquiring GPS to measure distance...'
                              : 'Waiting for phone GPS relay...',
                          style: TextStyle(
                            color: fg.withValues(alpha: 0.72),
                            fontSize: 11,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (onOpenRadar != null) ...[
                Expanded(
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: onOpenRadar,
                    icon: const Icon(Icons.radar, size: 16),
                    label: const Text('Radar', style: TextStyle(fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: fg,
                    side: BorderSide(color: fg.withValues(alpha: 0.45)),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => PlatformBridge.openMapLocation(
                    lat: loc.lat,
                    lng: loc.lng,
                    label: loc.label.isNotEmpty ? loc.label : 'MeshChat Peer',
                  ),
                  icon: const Icon(Icons.map_outlined, size: 16),
                  label: const Text('Maps', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TacticalMiniCompassDialPainter extends CustomPainter {
  final Color fg;
  final double? targetRelativeDeg;
  final double northAngleDeg;
  final bool hasTarget;

  const _TacticalMiniCompassDialPainter({
    required this.fg,
    required this.targetRelativeDeg,
    required this.northAngleDeg,
    required this.hasTarget,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 1;

    canvas.drawCircle(
      center,
      radius,
      Paint()..color = fg.withValues(alpha: 0.14),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = fg.withValues(alpha: 0.36)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // Draw N / E / S / W cardinal letters around bezel
    const cardinals = [('N', 0.0), ('E', 90.0), ('S', 180.0), ('W', 270.0)];
    final labelRadius = radius - 6.5;
    for (final (lbl, deg) in cardinals) {
      final rad = ((deg + northAngleDeg) - 90.0) * math.pi / 180.0;
      final pt = Offset(
        center.dx + labelRadius * math.cos(rad),
        center.dy + labelRadius * math.sin(rad),
      );
      final tp = TextPainter(
        text: TextSpan(
          text: lbl,
          style: TextStyle(
            color: lbl == 'N'
                ? const Color(0xFFFF5252)
                : fg.withValues(alpha: 0.72),
            fontSize: lbl == 'N' ? 8.5 : 7.2,
            fontWeight: lbl == 'N' ? FontWeight.w900 : FontWeight.w700,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(pt.dx - tp.width / 2, pt.dy - tp.height / 2));
    }

    if (hasTarget && targetRelativeDeg != null) {
      final rad = (targetRelativeDeg! - 90.0) * math.pi / 180.0;
      final arrowLen = radius - 11.5;
      final tip = Offset(
        center.dx + arrowLen * math.cos(rad),
        center.dy + arrowLen * math.sin(rad),
      );
      final leftWing = Offset(
        center.dx + (arrowLen * 0.48) * math.cos(rad + 2.45),
        center.dy + (arrowLen * 0.48) * math.sin(rad + 2.45),
      );
      final rightWing = Offset(
        center.dx + (arrowLen * 0.48) * math.cos(rad - 2.45),
        center.dy + (arrowLen * 0.48) * math.sin(rad - 2.45),
      );
      final tail = Offset(
        center.dx - (arrowLen * 0.22) * math.cos(rad),
        center.dy - (arrowLen * 0.22) * math.sin(rad),
      );

      final path = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(leftWing.dx, leftWing.dy)
        ..lineTo(tail.dx, tail.dy)
        ..lineTo(rightWing.dx, rightWing.dy)
        ..close();

      canvas.drawPath(path, Paint()..color = fg);
      canvas.drawCircle(center, 2.0, Paint()..color = fg.withValues(alpha: 0.7));
    }
  }

  @override
  bool shouldRepaint(covariant _TacticalMiniCompassDialPainter oldDelegate) {
    return oldDelegate.targetRelativeDeg != targetRelativeDeg ||
        oldDelegate.northAngleDeg != northAngleDeg ||
        oldDelegate.hasTarget != hasTarget ||
        oldDelegate.fg != fg;
  }
}

class _PollBubble extends StatelessWidget {
  final ChatMessage message;
  final String selfUsername;
  final Color fg;
  final void Function(List<int> selectedIndices) onVote;

  const _PollBubble({
    required this.message,
    required this.selfUsername,
    required this.fg,
    required this.onVote,
  });

  @override
  Widget build(BuildContext context) {
    final meta = message.metadataMap;
    final question = (meta['question'] as String?) ?? message.content;
    final options = (meta['options'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        const <String>[];
    final allowMultiple = (meta['allowMultiple'] as bool?) ?? false;

    final votes = <String, List<int>>{};
    final rawVotes = meta['votes'];
    if (rawVotes is Map) {
      for (final e in rawVotes.entries) {
        if (e.value is List) {
          votes[e.key.toString().toLowerCase()] = (e.value as List)
              .whereType<num>()
              .map((n) => n.toInt())
              .toList();
        }
      }
    }

    final me = selfUsername.toLowerCase();
    final myChoices = List<int>.from(votes[me] ?? const <int>[]);
    final optionVoters = List<List<String>>.generate(
      options.length,
      (i) => votes.entries
          .where((e) => e.value.contains(i))
          .map((e) => e.key)
          .toList(),
    );
    final totalVotes = votes.values.where((v) => v.isNotEmpty).length;

    return SizedBox(
      width: 256,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.poll_outlined, size: 16, color: fg),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  question,
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            allowMultiple ? 'Select one or more' : 'Select one',
            style: TextStyle(color: fg.withValues(alpha: 0.7), fontSize: 11),
          ),
          const SizedBox(height: 8),
          ...List.generate(options.length, (idx) {
            final voters = optionVoters[idx];
            final pct = totalVotes > 0 ? voters.length / totalVotes : 0.0;
            final selected = myChoices.contains(idx);
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () {
                  final next = List<int>.from(myChoices);
                  if (allowMultiple) {
                    if (selected) {
                      next.remove(idx);
                    } else {
                      next.add(idx);
                    }
                  } else {
                    next
                      ..clear()
                      ..add(idx);
                  }
                  onVote(next);
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Stack(
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: fg.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selected
                                ? fg
                                : fg.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              selected
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              size: 16,
                              color: fg,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                options[idx],
                                style: TextStyle(
                                  color: fg,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            Text(
                              '${voters.length}',
                              style: TextStyle(
                                color: fg.withValues(alpha: 0.85),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: pct.clamp(0.0, 1.0),
                            child: Container(
                              color: fg.withValues(alpha: 0.14),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: fg,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: totalVotes == 0
                  ? null
                  : () {
                      showDialog<void>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: Text(question),
                          content: SizedBox(
                            width: 320,
                            child: ListView.builder(
                              shrinkWrap: true,
                              itemCount: options.length,
                              itemBuilder: (_, i) {
                                final vs = optionVoters[i];
                                return ListTile(
                                  dense: true,
                                  title: Text(options[i]),
                                  subtitle: Text(
                                    vs.isEmpty
                                        ? 'No votes yet'
                                        : vs.map((u) => '@$u').join(', '),
                                  ),
                                  trailing: Text('${vs.length}'),
                                );
                              },
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(ctx).pop(),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      );
                    },
              child: Text(
                '$totalVotes ${totalVotes == 1 ? "vote" : "votes"} • View',
                style: const TextStyle(fontSize: 11.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showMessageInfoDialog(BuildContext context, ChatMessage msg) async {
  final fmt = DateFormat('MMM d, HH:mm:ss');
  final sentAt = fmt.format(DateTime.fromMillisecondsSinceEpoch(msg.timestamp));
  final readAt = msg.readAtMs != null && msg.readAtMs! > 0
      ? fmt.format(DateTime.fromMillisecondsSinceEpoch(msg.readAtMs!))
      : null;

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Message Info'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('From: @${msg.senderId}'),
          const SizedBox(height: 6),
          Text('Sent at: $sentAt'),
          const SizedBox(height: 6),
          Text('Status: ${msg.status.name.toUpperCase()}'),
          if (readAt != null) ...[
            const SizedBox(height: 6),
            Text('Read at: $readAt'),
          ],
          const SizedBox(height: 6),
          Text(
            'Mesh Route: ${msg.hopCount} ${msg.hopCount == 1 ? "hop" : "hops"}'
            '${msg.viaPath.isNotEmpty ? " (${msg.viaPath})" : ""}',
          ),
          if (msg.fileSizeBytes > 0) ...[
            const SizedBox(height: 6),
            Text('Size: ${MediaDownloadService.formatBytes(msg.fileSizeBytes)}'),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

class _NativeEmojiText extends StatelessWidget {
  final String emoji;
  final double fontSize;

  const _NativeEmojiText({
    required this.emoji,
    this.fontSize = 16,
  });

  @override
  Widget build(BuildContext context) {
    return Text(
      emoji,
      textScaler: TextScaler.noScaling,
      style: TextStyle(
        inherit: false,
        fontSize: fontSize,
        height: 1.15,
        color: null,
        fontFamily: Platform.isWindows
            ? 'Segoe UI Emoji'
            : Platform.isLinux
                ? 'Noto Color Emoji'
                : null,
        fontFamilyFallback: const [
          'Noto Color Emoji',
          'Segoe UI Emoji',
          'Apple Color Emoji',
        ],
      ),
    );
  }
}

class TypingIndicatorBubble extends StatefulWidget {
  final String? senderLabel;

  const TypingIndicatorBubble({
    super.key,
    this.senderLabel,
  });

  @override
  State<TypingIndicatorBubble> createState() => _TypingIndicatorBubbleState();
}

class _TypingIndicatorBubbleState extends State<TypingIndicatorBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dotColor = theme.colorScheme.onSurfaceVariant;

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(top: 4, bottom: 4),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        constraints: const BoxConstraints(maxWidth: 240),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(4),
            bottomRight: Radius.circular(16),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.senderLabel != null && widget.senderLabel!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  widget.senderLabel!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t = _controller.value;
                return SizedBox(
                  height: 16,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: List.generate(3, (index) {
                      final phase = (t - index * 0.18) % 1.0;
                      // Smooth half-sine pulse during active window [0.0, 0.55]
                      final wave = phase < 0.55
                          ? math.sin((phase / 0.55) * math.pi)
                          : 0.0;
                      final dy = -4.5 * wave;
                      final scale = 0.88 + (0.18 * wave);
                      final alpha = 0.42 + (0.58 * wave);

                      return Padding(
                        padding: EdgeInsets.only(right: index < 2 ? 5 : 0),
                        child: Transform.translate(
                          offset: Offset(0, dy),
                          child: Transform.scale(
                            scale: scale,
                            child: Container(
                              width: 7.5,
                              height: 7.5,
                              decoration: BoxDecoration(
                                color: dotColor.withValues(alpha: alpha),
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

