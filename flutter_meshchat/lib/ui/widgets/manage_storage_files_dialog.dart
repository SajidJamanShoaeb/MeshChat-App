import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/media_download_service.dart';
import '../../services/storage_manager_service.dart';
import '../../state/app_controller.dart';

class ManageStorageFilesDialog extends StatefulWidget {
  final AppController controller;
  const ManageStorageFilesDialog({super.key, required this.controller});

  static Future<bool> show(
    BuildContext context,
    AppController controller,
  ) async {
    final deleted = await showDialog<bool>(
      context: context,
      builder: (_) => ManageStorageFilesDialog(controller: controller),
    );
    return deleted == true;
  }

  @override
  State<ManageStorageFilesDialog> createState() =>
      _ManageStorageFilesDialogState();
}

class _ManageStorageFilesDialogState extends State<ManageStorageFilesDialog> {
  List<StorageFileItem> _files = [];
  final Set<String> _selectedPaths = {};
  bool _loading = true;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _loadFiles();
  }

  Future<void> _loadFiles() async {
    setState(() => _loading = true);
    final items = await widget.controller.listCachedFiles();
    if (!mounted) return;
    setState(() {
      _files = items;
      _selectedPaths.clear();
      _loading = false;
    });
  }

  Future<void> _deleteSelected() async {
    if (_selectedPaths.isEmpty || _deleting) return;
    setState(() => _deleting = true);
    final res = await widget.controller.deleteSelectedCachedFiles(
      _selectedPaths.toList(),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Deleted ${res.deletedFiles} files (${StorageManagerService.formatBytes(res.freedBytes)} freed).',
        ),
      ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selectedBytes = _files
        .where((f) => _selectedPaths.contains(f.path))
        .fold<int>(0, (sum, f) => sum + f.sizeBytes);

    return AlertDialog(
      title: const Text('Manage & Select Files to Delete'),
      content: SizedBox(
        width: 460,
        height: 400,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _files.isEmpty
                ? const Center(
                    child: Text(
                      'No cached media, incomplete downloads, or APK files found.',
                      textAlign: TextAlign.center,
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Partial/incomplete files are kept safely for 14 days unless manually deleted here.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          TextButton(
                            onPressed: () {
                              setState(() {
                                if (_selectedPaths.length == _files.length) {
                                  _selectedPaths.clear();
                                } else {
                                  _selectedPaths
                                    ..clear()
                                    ..addAll(_files.map((e) => e.path));
                                }
                              });
                            },
                            child: Text(
                              _selectedPaths.length == _files.length
                                  ? 'Deselect All'
                                  : 'Select All (${_files.length})',
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () {
                              setState(() {
                                _selectedPaths
                                  ..clear()
                                  ..addAll(
                                    _files
                                        .where((e) => e.isPartial)
                                        .map((e) => e.path),
                                  );
                              });
                            },
                            child: const Text('Partial Only'),
                          ),
                        ],
                      ),
                      const Divider(height: 4),
                      Expanded(
                        child: ListView.builder(
                          itemCount: _files.length,
                          itemBuilder: (ctx, i) {
                            final item = _files[i];
                            final checked = _selectedPaths.contains(item.path);
                            final modStr = DateFormat('MMM d, HH:mm').format(
                              DateTime.fromMillisecondsSinceEpoch(
                                item.modifiedAtMs,
                              ),
                            );
                            return CheckboxListTile(
                              dense: true,
                              value: checked,
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    _selectedPaths.add(item.path);
                                  } else {
                                    _selectedPaths.remove(item.path);
                                  }
                                });
                              },
                              secondary: item.isPartial
                                  ? const Icon(
                                      Icons.timelapse_rounded,
                                      color: Colors.orange,
                                    )
                                  : Icon(
                                      Icons.open_in_new,
                                      color: theme.colorScheme.primary,
                                    ),
                              title: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${item.category} • ${StorageManagerService.formatBytes(item.sizeBytes)} • $modStr',
                                style: theme.textTheme.bodySmall,
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
      ),
      actions: [
        TextButton(
          onPressed: _deleting ? null : () => Navigator.of(context).pop(false),
          child: const Text('Close'),
        ),
        if (_files.isNotEmpty)
          OutlinedButton.icon(
            onPressed: _selectedPaths.length == 1
                ? () => MediaDownloadService.openSaved(_selectedPaths.first)
                : null,
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: const Text('Open'),
          ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: _selectedPaths.isEmpty || _deleting ? null : _deleteSelected,
          icon: _deleting
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.delete_outline, size: 18),
          label: Text(
            _selectedPaths.isEmpty
                ? 'Delete'
                : 'Delete (${_selectedPaths.length} • ${StorageManagerService.formatBytes(selectedBytes)})',
          ),
        ),
      ],
    );
  }
}
