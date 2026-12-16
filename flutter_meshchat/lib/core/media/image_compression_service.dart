import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class CompressedImageResult {
  final Uint8List jpegBytes;
  final String localPath;

  const CompressedImageResult({
    required this.jpegBytes,
    required this.localPath,
  });
}

class ImageCompressionService {
  static Future<CompressedImageResult?> compressAndSave({
    required String sourcePath,
    required String messageId,
  }) async {
    final rawBytes = await File(sourcePath).readAsBytes();
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) return null;

    final resized = decoded.width > 960 || decoded.height > 960
        ? img.copyResize(
            decoded,
            width: decoded.width >= decoded.height ? 960 : null,
            height: decoded.height > decoded.width ? 960 : null,
          )
        : decoded;

    var quality = 78;
    var jpeg = Uint8List.fromList(img.encodeJpg(resized, quality: quality));
    while (jpeg.length > 380000 && quality > 35) {
      quality -= 12;
      jpeg = Uint8List.fromList(img.encodeJpg(resized, quality: quality));
    }

    final savedPath = await saveIncomingBytes(messageId: messageId, bytes: jpeg);
    return CompressedImageResult(jpegBytes: jpeg, localPath: savedPath);
  }

  /// Compresses a picked image to a small ~80x80 square JPEG base64 thumbnail
  /// (~2-6 KB) suitable for offline Wi-Fi TCP and chunked BLE handshakes.
  static Future<String?> compressAvatarToBase64(String sourcePath) async {
    try {
      final rawBytes = await File(sourcePath).readAsBytes();
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return null;

      final square = img.copyResizeCropSquare(
        decoded,
        size: 80,
        interpolation: img.Interpolation.linear,
      );

      var quality = 72;
      var jpeg = Uint8List.fromList(img.encodeJpg(square, quality: quality));
      while (jpeg.length > 7500 && quality > 30) {
        quality -= 10;
        jpeg = Uint8List.fromList(img.encodeJpg(square, quality: quality));
      }
      return base64Encode(jpeg);
    } catch (_) {
      return null;
    }
  }

  static Future<String> saveIncomingBytes({
    required String messageId,
    required Uint8List bytes,
  }) async {
    final baseDir = await getApplicationDocumentsDirectory();
    final mediaDir = Directory(p.join(baseDir.path, 'chat_media'));
    if (!await mediaDir.exists()) {
      await mediaDir.create(recursive: true);
    }
    final sanitizedId = messageId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final filePath = p.join(mediaDir.path, 'img_$sanitizedId.jpg');
    await File(filePath).writeAsBytes(bytes, flush: true);
    return filePath;
  }

  static Future<Directory> ensureChatMediaDir() async {
    final baseDir = await getApplicationDocumentsDirectory();
    final mediaDir = Directory(p.join(baseDir.path, 'chat_media'));
    if (!await mediaDir.exists()) {
      await mediaDir.create(recursive: true);
    }
    return mediaDir;
  }

  static Future<String> copyVideoToChatMedia({
    required String sourcePath,
    required String messageId,
  }) async {
    final mediaDir = await ensureChatMediaDir();
    final sanitizedId = messageId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final ext = p.extension(sourcePath).toLowerCase();
    final safeExt = ext.isNotEmpty && ext.length <= 6 ? ext : '.mp4';
    final destPath = p.join(mediaDir.path, 'vid_$sanitizedId$safeExt');
    await File(sourcePath).copy(destPath);
    return destPath;
  }

  static Future<String> videoDestinationPath({
    required String messageId,
    String fileName = 'video.mp4',
  }) async {
    final mediaDir = await ensureChatMediaDir();
    final sanitizedId = messageId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final ext = p.extension(fileName).toLowerCase();
    final safeExt = ext.isNotEmpty && ext.length <= 6 ? ext : '.mp4';
    return p.join(mediaDir.path, 'vid_$sanitizedId$safeExt');
  }

  static Future<void> saveVideoThumbnailBytes({
    required String videoPath,
    required Uint8List jpegBytes,
  }) async {
    if (videoPath.isEmpty || jpegBytes.isEmpty) return;
    await File('$videoPath.thumb.jpg').writeAsBytes(jpegBytes, flush: true);
  }

  static String thumbnailPathForVideo(String videoPath) => '$videoPath.thumb.jpg';

  static Future<String> copyFileToChatMedia({
    required String sourcePath,
    required String messageId,
    String? preferredFileName,
  }) async {
    final dest = await fileDestinationPath(
      messageId: messageId,
      fileName: preferredFileName ?? p.basename(sourcePath),
    );
    await File(sourcePath).copy(dest);
    return dest;
  }

  static Future<String> fileDestinationPath({
    required String messageId,
    required String fileName,
  }) async {
    final mediaDir = await ensureChatMediaDir();
    final sanitizedId = messageId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final ext = p.extension(fileName);
    final base = p.basenameWithoutExtension(fileName)
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final safeBase = base.isEmpty ? 'file' : base;
    final safeExt = ext.length <= 10 ? ext : '';
    return p.join(mediaDir.path, 'doc_${sanitizedId}_$safeBase$safeExt');
  }

  static Future<String> voiceNotePath({required String messageId}) async {
    final mediaDir = await ensureChatMediaDir();
    final sanitizedId = messageId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    return p.join(mediaDir.path, 'voice_$sanitizedId.wav');
  }

  static Future<String> partialMediaPath({
    required String messageId,
    required String fileName,
  }) async {
    final mediaDir = await ensureChatMediaDir();
    final sanitizedId = messageId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final ext = p.extension(fileName);
    final base = p.basenameWithoutExtension(fileName)
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final safeBase = base.isEmpty ? 'media' : base;
    final safeExt = ext.length <= 10 ? ext : '.bin';
    return p.join(mediaDir.path, 'partial_${sanitizedId}_$safeBase$safeExt');
  }
}
