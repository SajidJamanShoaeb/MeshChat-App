import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class StorageBreakdown {
  final int photosBytes;
  final int photosCount;
  final int videosBytes;
  final int videosCount;
  final int voiceBytes;
  final int voiceCount;
  final int storiesAndDocsBytes;
  final int storiesAndDocsCount;
  final int cacheApkBytes;
  final int cacheApkCount;

  const StorageBreakdown({
    this.photosBytes = 0,
    this.photosCount = 0,
    this.videosBytes = 0,
    this.videosCount = 0,
    this.voiceBytes = 0,
    this.voiceCount = 0,
    this.storiesAndDocsBytes = 0,
    this.storiesAndDocsCount = 0,
    this.cacheApkBytes = 0,
    this.cacheApkCount = 0,
  });

  int get totalBytes =>
      photosBytes +
      videosBytes +
      voiceBytes +
      storiesAndDocsBytes +
      cacheApkBytes;

  int get totalFiles =>
      photosCount +
      videosCount +
      voiceCount +
      storiesAndDocsCount +
      cacheApkCount;

  String get formattedTotal => StorageManagerService.formatBytes(totalBytes);
}

class StorageClearResult {
  final int deletedFiles;
  final int freedBytes;

  const StorageClearResult({
    required this.deletedFiles,
    required this.freedBytes,
  });
}

class StorageFileItem {
  final String path;
  final String name;
  final int sizeBytes;
  final int modifiedAtMs;
  final bool isPartial;
  final String category;

  const StorageFileItem({
    required this.path,
    required this.name,
    required this.sizeBytes,
    required this.modifiedAtMs,
    this.isPartial = false,
    this.category = 'Media',
  });
}

class StorageManagerService {
  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  static Future<Directory?> _chatMediaDir() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'chat_media'));
      if (await dir.exists()) return dir;
    } catch (_) {}
    return null;
  }

  static Future<List<Directory>> _shareCacheDirs() async {
    final dirs = <Directory>[];
    final seenPaths = <String>{};
    for (final fn in [getTemporaryDirectory, getApplicationCacheDirectory]) {
      try {
        final root = await fn();
        final share = Directory(p.join(root.path, 'share'));
        if (await share.exists() && seenPaths.add(share.path)) {
          dirs.add(share);
        }
      } catch (_) {}
    }
    return dirs;
  }

  static Future<StorageBreakdown> getStorageBreakdown() async {
    var photosBytes = 0;
    var photosCount = 0;
    var videosBytes = 0;
    var videosCount = 0;
    var voiceBytes = 0;
    var voiceCount = 0;
    var storiesDocsBytes = 0;
    var storiesDocsCount = 0;
    var cacheApkBytes = 0;
    var cacheApkCount = 0;

    final mediaDir = await _chatMediaDir();
    if (mediaDir != null) {
      try {
        await for (final entity in mediaDir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path).toLowerCase();
          final len = await entity.length();
          if (name.startsWith('img_story_') || name.startsWith('doc_')) {
            storiesDocsBytes += len;
            storiesDocsCount++;
          } else if (name.startsWith('vid_') || name.endsWith('.thumb.jpg')) {
            videosBytes += len;
            videosCount++;
          } else if (name.startsWith('img_')) {
            photosBytes += len;
            photosCount++;
          } else if (name.startsWith('voice_')) {
            voiceBytes += len;
            voiceCount++;
          } else {
            storiesDocsBytes += len;
            storiesDocsCount++;
          }
        }
      } catch (_) {}
    }

    for (final shareDir in await _shareCacheDirs()) {
      try {
        await for (final entity in shareDir.list(followLinks: false)) {
          if (entity is! File) continue;
          cacheApkBytes += await entity.length();
          cacheApkCount++;
        }
      } catch (_) {}
    }

    return StorageBreakdown(
      photosBytes: photosBytes,
      photosCount: photosCount,
      videosBytes: videosBytes,
      videosCount: videosCount,
      voiceBytes: voiceBytes,
      voiceCount: voiceCount,
      storiesAndDocsBytes: storiesDocsBytes,
      storiesAndDocsCount: storiesDocsCount,
      cacheApkBytes: cacheApkBytes,
      cacheApkCount: cacheApkCount,
    );
  }

  static Future<StorageClearResult> clearMediaCache() async {
    var deletedFiles = 0;
    var freedBytes = 0;

    final mediaDir = await _chatMediaDir();
    if (mediaDir != null) {
      try {
        await for (final entity in mediaDir.list(followLinks: false)) {
          if (entity is! File) continue;
          try {
            final len = await entity.length();
            await entity.delete();
            deletedFiles++;
            freedBytes += len;
          } catch (_) {}
        }
      } catch (_) {}
    }

    for (final shareDir in await _shareCacheDirs()) {
      try {
        await for (final entity in shareDir.list(followLinks: false)) {
          if (entity is! File) continue;
          try {
            final len = await entity.length();
            await entity.delete();
            deletedFiles++;
            freedBytes += len;
          } catch (_) {}
        }
      } catch (_) {}
    }

    return StorageClearResult(
      deletedFiles: deletedFiles,
      freedBytes: freedBytes,
    );
  }

  static Future<List<StorageFileItem>> listAllCachedFiles() async {
    final items = <StorageFileItem>[];
    final mediaDir = await _chatMediaDir();
    if (mediaDir != null) {
      try {
        await for (final entity in mediaDir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          final lower = name.toLowerCase();
          if (lower.endsWith('.ckpt.json') || lower.endsWith('.thumb.jpg')) {
            continue;
          }
          try {
            final len = await entity.length();
            final mod = await entity.lastModified();
            final isPart =
                lower.endsWith('.part') || lower.startsWith('partial_');
            final cat = isPart
                ? 'Incomplete / Partial'
                : lower.startsWith('vid_')
                    ? 'Video'
                    : lower.startsWith('img_story_')
                        ? 'Story'
                        : lower.startsWith('img_')
                            ? 'Photo'
                            : lower.startsWith('voice_')
                                ? 'Voice'
                                : 'File';
            items.add(
              StorageFileItem(
                path: entity.path,
                name: name,
                sizeBytes: len,
                modifiedAtMs: mod.millisecondsSinceEpoch,
                isPartial: isPart,
                category: cat,
              ),
            );
          } catch (_) {}
        }
      } catch (_) {}
    }
    for (final shareDir in await _shareCacheDirs()) {
      try {
        await for (final entity in shareDir.list(followLinks: false)) {
          if (entity is! File) continue;
          try {
            final len = await entity.length();
            final mod = await entity.lastModified();
            items.add(
              StorageFileItem(
                path: entity.path,
                name: p.basename(entity.path),
                sizeBytes: len,
                modifiedAtMs: mod.millisecondsSinceEpoch,
                isPartial: false,
                category: 'APK / Cache',
              ),
            );
          } catch (_) {}
        }
      } catch (_) {}
    }
    items.sort((a, b) => b.modifiedAtMs.compareTo(a.modifiedAtMs));
    return items;
  }

  static Future<StorageClearResult> deleteSelectedFiles(
    List<String> paths,
  ) async {
    var deletedFiles = 0;
    var freedBytes = 0;
    for (final path in paths) {
      if (path.trim().isEmpty) continue;
      final file = File(path);
      try {
        if (await file.exists()) {
          final len = await file.length();
          await file.delete();
          deletedFiles++;
          freedBytes += len;
        }
      } catch (_) {}
      // Clean sibling checkpoint / thumb / temp parts if present
      for (final suffix in ['.ckpt.json', '.part', '.thumb.jpg']) {
        final sibling = File('$path$suffix');
        try {
          if (await sibling.exists()) {
            final len = await sibling.length();
            await sibling.delete();
            deletedFiles++;
            freedBytes += len;
          }
        } catch (_) {}
      }
      final base = p.basename(path);
      if (base.startsWith('partial_')) {
        final dir = p.dirname(path);
        final idx = base.indexOf('_', 8);
        if (idx > 8) {
          final idPart = base.substring(8, idx);
          final dirObj = Directory(dir);
          try {
            await for (final e in dirObj.list(followLinks: false)) {
              if (e is! File) continue;
              final bn = p.basename(e.path);
              if (bn.contains(idPart) &&
                  (bn.endsWith('.ckpt.json') || bn.endsWith('.part'))) {
                final len = await e.length();
                await e.delete();
                deletedFiles++;
                freedBytes += len;
              }
            }
          } catch (_) {}
        }
      }
    }
    return StorageClearResult(
      deletedFiles: deletedFiles,
      freedBytes: freedBytes,
    );
  }

  static Future<int> autoCleanExpiredCache() async {
    var cleaned = 0;
    final now = DateTime.now();

    final mediaDir = await _chatMediaDir();
    if (mediaDir != null) {
      try {
        await for (final entity in mediaDir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path).toLowerCase();
          try {
            final modified = await entity.lastModified();
            // Purge expired 24h story media (with 2h grace)
            if (name.startsWith('img_story_') &&
                now.difference(modified).inHours >= 26) {
              await entity.delete();
              cleaned++;
            } else if ((name.endsWith('.part') ||
                    name.startsWith('partial_') ||
                    name.endsWith('.ckpt.json')) &&
                now.difference(modified).inHours >= 336) {
              // Keep incomplete/partial downloads & resume checkpoints for 14 days (336h)
              await entity.delete();
              cleaned++;
            }
          } catch (_) {}
        }
      } catch (_) {}
    }

    for (final shareDir in await _shareCacheDirs()) {
      try {
        await for (final entity in shareDir.list(followLinks: false)) {
          if (entity is! File) continue;
          try {
            final modified = await entity.lastModified();
            if (now.difference(modified).inMinutes >= 60) {
              await entity.delete();
              cleaned++;
            }
          } catch (_) {}
        }
      } catch (_) {}
    }

    return cleaned;
  }
}
