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
            // Purge expired 24h story media (with 2h grace) & leftover temp parts
            if (name.startsWith('img_story_') &&
                now.difference(modified).inHours >= 26) {
              await entity.delete();
              cleaned++;
            } else if (name.endsWith('.part') &&
                now.difference(modified).inHours >= 24) {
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
