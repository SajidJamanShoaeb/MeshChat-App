import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../models/mesh_models.dart';
import '../../services/media_download_service.dart';
import '../../state/app_controller.dart';
import '../widgets/manage_storage_files_dialog.dart';

class SharedMediaScreen extends StatefulWidget {
  final AppController controller;
  final String conversationKey;
  final String title;

  const SharedMediaScreen({
    super.key,
    required this.controller,
    required this.conversationKey,
    required this.title,
  });

  @override
  State<SharedMediaScreen> createState() => _SharedMediaScreenState();
}

class _SharedMediaScreenState extends State<SharedMediaScreen> {
  List<ChatMessage> _items = [];
  bool _loading = true;
  final Set<String> _savingIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await widget.controller.getSharedMedia(widget.conversationKey);
    if (!mounted) return;
    setState(() {
      _items = res;
      _loading = false;
    });
  }

  Future<void> _downloadItem(ChatMessage msg) async {
    setState(() => _savingIds.add(msg.id));
    final res = await MediaDownloadService.saveToDevice(msg);
    if (res.ok) {
      await widget.controller.markMediaDownloaded(
        messageId: msg.id,
        savedPath: res.savedPath,
        conversationKey: widget.conversationKey,
      );
      await _load();
    }
    if (!mounted) return;
    setState(() => _savingIds.remove(msg.id));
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

  @override
  Widget build(BuildContext context) {
    final photos = _items.where((m) => m.kind == MessageKind.image).toList();
    final videos = _items.where((m) => m.kind == MessageKind.video).toList();
    final audio = _items.where((m) => m.kind == MessageKind.audio).toList();
    final files = _items.where((m) => m.kind == MessageKind.file).toList();

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text('Media • ${widget.title}'),
          actions: [
            IconButton(
              tooltip: 'Manage & Select Files to Delete',
              icon: const Icon(Icons.checklist_rtl),
              onPressed: () async {
                final deleted = await ManageStorageFilesDialog.show(
                  context,
                  widget.controller,
                );
                if (deleted) {
                  await _load();
                }
              },
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: 'Photos (${photos.length})'),
              Tab(text: 'Videos (${videos.length})'),
              Tab(text: 'Audio (${audio.length})'),
              Tab(text: 'Files (${files.length})'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  _buildPhotosGrid(photos),
                  _buildList(videos, Icons.videocam_outlined),
                  _buildList(audio, Icons.graphic_eq),
                  _buildList(files, Icons.insert_drive_file_outlined),
                ],
              ),
      ),
    );
  }

  Widget _buildPhotosGrid(List<ChatMessage> photos) {
    if (photos.isEmpty) {
      return const Center(child: Text('No shared photos yet'));
    }
    return GridView.builder(
      padding: const EdgeInsets.all(10),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
      ),
      itemCount: photos.length,
      itemBuilder: (ctx, i) {
        final msg = photos[i];
        final path = msg.mediaLocalPath ?? '';
        final exists = path.isNotEmpty && File(path).existsSync();
        return Stack(
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: exists
                  ? InkWell(
                      onTap: () => showDialog<void>(
                        context: ctx,
                        builder: (dCtx) => Dialog(
                          backgroundColor: Colors.black,
                          child: InteractiveViewer(child: Image.file(File(path))),
                        ),
                      ),
                      child: Image.file(File(path), fit: BoxFit.cover),
                    )
                  : Container(
                      color: Colors.black12,
                      child: const Icon(Icons.broken_image_outlined),
                    ),
            ),
            if (exists)
              Positioned(
                right: 4,
                bottom: 4,
                child: CircleAvatar(
                  radius: 15,
                  backgroundColor: Colors.black54,
                  child: _savingIds.contains(msg.id)
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : IconButton(
                          padding: EdgeInsets.zero,
                          iconSize: 16,
                          color: msg.isDownloaded
                              ? Colors.lightGreenAccent
                              : Colors.white,
                          icon: Icon(
                            msg.isDownloaded ? Icons.check : Icons.download,
                          ),
                          onPressed: () => _downloadItem(msg),
                        ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildList(List<ChatMessage> items, IconData icon) {
    if (items.isEmpty) {
      return const Center(child: Text('Nothing shared in this category yet'));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(10),
      itemCount: items.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final msg = items[i];
        final time = DateFormat('MMM d, HH:mm').format(
          DateTime.fromMillisecondsSinceEpoch(msg.timestamp),
        );
        final size = msg.fileSizeBytes > 0
            ? '${MediaDownloadService.formatBytes(msg.fileSizeBytes)} • '
            : '';
        final saving = _savingIds.contains(msg.id);
        return ListTile(
          leading: CircleAvatar(child: Icon(icon)),
          title: Text(msg.content, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('$size$time'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (msg.mediaLocalPath != null &&
                  File(msg.mediaLocalPath!).existsSync())
                IconButton(
                  tooltip: 'Open',
                  icon: const Icon(Icons.open_in_new),
                  onPressed: () =>
                      MediaDownloadService.openSaved(msg.mediaLocalPath!),
                ),
              if (saving)
                const Padding(
                  padding: EdgeInsets.all(10),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                IconButton(
                  tooltip: msg.isDownloaded ? 'Downloaded' : 'Save to Device',
                  icon: Icon(
                    msg.isDownloaded ? Icons.check_circle : Icons.download,
                    color: msg.isDownloaded ? Colors.green : null,
                  ),
                  onPressed: () => _downloadItem(msg),
                ),
            ],
          ),
        );
      },
    );
  }
}
