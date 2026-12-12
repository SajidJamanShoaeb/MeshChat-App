import 'dart:io';
import 'package:path/path.dart' as p;

import '../models/mesh_models.dart';
import '../network/platform_bridge.dart';

class MediaDownloadResult {
  final bool ok;
  final String savedPath;
  final String displayLocation;
  final String mimeType;
  final String? error;

  const MediaDownloadResult({
    required this.ok,
    this.savedPath = '',
    this.displayLocation = '',
    this.mimeType = '*/*',
    this.error,
  });
}

class MediaDownloadService {
  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static Future<int> resolveFileSizeBytes(ChatMessage msg) async {
    if (msg.fileSizeBytes > 0) return msg.fileSizeBytes;
    final path = msg.mediaLocalPath;
    if (path == null || path.isEmpty) return 0;
    try {
      final f = File(path);
      if (await f.exists()) {
        return await f.length();
      }
    } catch (_) {}
    return 0;
  }

  static Future<MediaDownloadResult> saveToDevice(ChatMessage msg) async {
    final sourcePath = msg.mediaLocalPath ?? '';
    if (sourcePath.isEmpty) {
      return const MediaDownloadResult(ok: false, error: 'Media file unavailable');
    }
    final src = File(sourcePath);
    if (!await src.exists()) {
      return const MediaDownloadResult(ok: false, error: 'Source file not found on disk');
    }

    final fileName = _resolveDownloadFileName(msg, sourcePath);
    final kindStr = switch (msg.kind) {
      MessageKind.image => 'image',
      MessageKind.video => 'video',
      MessageKind.audio => 'audio',
      _ => 'file',
    };

    if (Platform.isAndroid) {
      final res = await PlatformBridge.saveMediaToPublicStorage(
        sourcePath: sourcePath,
        kind: kindStr,
        fileName: fileName,
      );
      if (res['ok'] == true) {
        return MediaDownloadResult(
          ok: true,
          savedPath: (res['uri'] as String?) ?? '',
          displayLocation: (res['displayPath'] as String?) ?? 'Gallery / Downloads',
          mimeType: (res['mimeType'] as String?) ?? '*/*',
        );
      }
      return MediaDownloadResult(
        ok: false,
        error: (res['error'] as String?) ?? 'Unable to save media',
      );
    }

    // Windows & Linux -> ~/Downloads/MeshChat
    try {
      final home = Platform.environment['HOME'] ??
          Platform.environment['USERPROFILE'] ??
          Directory.current.path;
      final downloadsDir = Directory(p.join(home, 'Downloads', 'MeshChat'));
      if (!await downloadsDir.exists()) {
        await downloadsDir.create(recursive: true);
      }
      var targetPath = p.join(downloadsDir.path, fileName);
      if (await File(targetPath).exists()) {
        final stem = p.basenameWithoutExtension(fileName);
        final ext = p.extension(fileName);
        targetPath = p.join(
          downloadsDir.path,
          '${stem}_${DateTime.now().millisecondsSinceEpoch}$ext',
        );
      }
      await src.copy(targetPath);
      return MediaDownloadResult(
        ok: true,
        savedPath: targetPath,
        displayLocation: 'Downloads/MeshChat/${p.basename(targetPath)}',
        mimeType: '*/*',
      );
    } catch (e) {
      return MediaDownloadResult(ok: false, error: e.toString());
    }
  }

  static Future<bool> openSaved(String path, {String mimeType = '*/*'}) {
    return PlatformBridge.openSavedFile(path: path, mimeType: mimeType);
  }

  static String _resolveDownloadFileName(ChatMessage msg, String sourcePath) {
    final textName = msg.content.trim();
    if (msg.kind == MessageKind.file &&
        textName.isNotEmpty &&
        !textName.contains('\n') &&
        textName.length <= 120) {
      return textName.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
    }
    final base = p.basename(sourcePath);
    if (base.isNotEmpty) {
      return base;
    }
    final ext = switch (msg.kind) {
      MessageKind.image => 'jpg',
      MessageKind.video => 'mp4',
      MessageKind.audio => 'wav',
      _ => 'bin',
    };
    return 'meshchat_${msg.id}.$ext';
  }
}
