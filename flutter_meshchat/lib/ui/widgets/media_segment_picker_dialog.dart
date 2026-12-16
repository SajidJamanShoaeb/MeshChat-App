import 'package:flutter/material.dart';

import '../../models/mesh_models.dart';
import '../../services/storage_manager_service.dart';

/// Interactive 50MB Segment Picker shown when sending large videos/files (>50MB).
/// Returns the selected 0-based segment indices, or `null` if cancelled.
class MediaSegmentPickerDialog extends StatefulWidget {
  final String fileName;
  final int totalSizeBytes;
  final List<MediaSegmentInfo> segments;

  const MediaSegmentPickerDialog({
    super.key,
    required this.fileName,
    required this.totalSizeBytes,
    required this.segments,
  });

  static Future<List<int>?> show(
    BuildContext context, {
    required String fileName,
    required int totalSizeBytes,
    required List<MediaSegmentInfo> segments,
  }) {
    return showDialog<List<int>>(
      context: context,
      builder: (_) => MediaSegmentPickerDialog(
        fileName: fileName,
        totalSizeBytes: totalSizeBytes,
        segments: segments,
      ),
    );
  }

  @override
  State<MediaSegmentPickerDialog> createState() =>
      _MediaSegmentPickerDialogState();
}

class _MediaSegmentPickerDialogState extends State<MediaSegmentPickerDialog> {
  late final Set<int> _selected;
  bool _manualMode = false;

  @override
  void initState() {
    super.initState();
    _selected = widget.segments
        .where((s) => s.selected)
        .map((s) => s.segmentIndex)
        .toSet();
    if (_selected.isEmpty && widget.segments.isNotEmpty) {
      _selected.addAll(widget.segments.map((s) => s.segmentIndex));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totalFormatted = StorageManagerService.formatBytes(widget.totalSizeBytes);

    return AlertDialog(
      title: const Text('Large File Transfer (50 MB Parts)'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${widget.fileName} ($totalFormatted • ${widget.segments.length} parts)',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Send all parts sequentially with 20s relay load-sharing, or choose specific 50 MB parts to send or resume.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              if (!_manualMode) ...[
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop(
                      widget.segments.map((s) => s.segmentIndex).toList(),
                    );
                  },
                  icon: const Icon(Icons.playlist_add_check_rounded),
                  label: Text(
                    'Send All Parts (${widget.segments.length} × 50 MB)',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => setState(() => _manualMode = true),
                  icon: const Icon(Icons.checklist_rounded),
                  label: const Text('Select Parts Manually'),
                ),
              ] else ...[
                Row(
                  children: [
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _selected
                            ..clear()
                            ..addAll(widget.segments.map((s) => s.segmentIndex));
                        });
                      },
                      child: const Text('Select All'),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _selected
                            ..clear()
                            ..addAll(
                              widget.segments
                                  .where((s) => !s.isAlreadySent)
                                  .map((s) => s.segmentIndex),
                            );
                        });
                      },
                      child: const Text('Pending Only'),
                    ),
                  ],
                ),
                const Divider(height: 8),
                ...widget.segments.map((seg) {
                  final checked = _selected.contains(seg.segmentIndex);
                  final statusColor = seg.isAlreadySent
                      ? Colors.green.shade700
                      : seg.isPartial
                          ? Colors.orange.shade700
                          : theme.colorScheme.onSurfaceVariant;
                  return CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: checked,
                    onChanged: (v) {
                      setState(() {
                        if (v == true) {
                          _selected.add(seg.segmentIndex);
                        } else {
                          _selected.remove(seg.segmentIndex);
                        }
                      });
                    },
                    title: Text(
                      '${seg.rangeLabel} (${StorageManagerService.formatBytes(seg.sizeBytes)})',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      seg.statusLabel,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: statusColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                }),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        if (_manualMode)
          FilledButton(
            onPressed: _selected.isEmpty
                ? null
                : () {
                    final sorted = _selected.toList()..sort();
                    Navigator.of(context).pop(sorted);
                  },
            child: Text('Send Selected (${_selected.length})'),
          ),
      ],
    );
  }
}
