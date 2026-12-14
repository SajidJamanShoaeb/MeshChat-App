import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../network/platform_bridge.dart';

class OfflineAppShareServer extends ChangeNotifier {
  static const int preferredPort = 8080;

  HttpServer? _server;
  bool _starting = false;
  String? _error;

  File? _hostedFile;
  String _hostedFileName = 'MeshChat.apk';
  String _versionName = '1.0.0';
  int _hostedFileSizeBytes = 0;
  bool _isApk = true;

  int _port = preferredPort;
  List<String> _candidateIps = [];
  String _selectedIp = '';

  int _activeTransfers = 0;
  int _downloadsCompleted = 0;
  String? _lastClientIp;

  bool get isRunning => _server != null;
  bool get isStarting => _starting;
  String? get error => _error;

  String? get hostedFilePath => _hostedFile?.path;
  String get hostedFileName => _hostedFileName;
  String get versionName => _versionName;
  int get hostedFileSizeBytes => _hostedFileSizeBytes;
  bool get isApk => _isApk;

  int get port => _port;
  List<String> get candidateIps => List.unmodifiable(_candidateIps);
  String get selectedIp => _selectedIp;

  int get activeTransfers => _activeTransfers;
  int get downloadsCompleted => _downloadsCompleted;
  String? get lastClientIp => _lastClientIp;

  String get downloadRouteName => _isApk ? 'MeshChat.apk' : _hostedFileName;

  String get directDownloadUrl {
    final host = _selectedIp.isNotEmpty
        ? _selectedIp
        : (Platform.isLinux
            ? '10.42.0.1'
            : (Platform.isWindows ? '192.168.137.1' : '192.168.43.1'));
    return 'http://$host:$_port/$downloadRouteName';
  }

  String get landingPageUrl {
    final host = _selectedIp.isNotEmpty
        ? _selectedIp
        : (Platform.isLinux
            ? '10.42.0.1'
            : (Platform.isWindows ? '192.168.137.1' : '192.168.43.1'));
    return 'http://$host:$_port/';
  }

  void selectIp(String ip) {
    final clean = ip.trim();
    if (clean.isEmpty || clean == _selectedIp) return;
    _selectedIp = clean;
    notifyListeners();
  }

  Future<bool> start({String? customFilePath}) async {
    if (_starting) return isRunning;
    _starting = true;
    _error = null;
    notifyListeners();

    try {
      await _resolveInstallerFile(customFilePath: customFilePath);
      if (_hostedFile == null || !await _hostedFile!.exists()) {
        _error = Platform.isAndroid
            ? 'Could not access installed MeshChat APK.'
            : 'No local installer found. Select a MeshChat .apk file to share.';
        _starting = false;
        notifyListeners();
        return false;
      }

      await refreshNetworkInterfaces();

      if (_server == null) {
        try {
          _server = await HttpServer.bind(
            InternetAddress.anyIPv4,
            preferredPort,
            shared: true,
          );
          _port = _server!.port;
        } on SocketException {
          _server = await HttpServer.bind(
            InternetAddress.anyIPv4,
            0,
            shared: true,
          );
          _port = _server!.port;
        }
        _server!.listen(
          _handleRequest,
          onError: (Object err) {
            _error = err.toString();
            notifyListeners();
          },
          cancelOnError: false,
        );
      }

      _starting = false;
      notifyListeners();
      return true;
    } catch (e) {
      _error = 'Failed to start offline share server: $e';
      _starting = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> setCustomInstallerFile(String filePath) async {
    final f = File(filePath);
    if (!await f.exists()) return;
    _hostedFile = f;
    final segments = f.uri.pathSegments;
    final rawName = segments.isNotEmpty ? segments.last : 'MeshChat.apk';
    _isApk = rawName.toLowerCase().endsWith('.apk');
    _hostedFileName = _isApk ? 'MeshChat.apk' : rawName;
    _hostedFileSizeBytes = await f.length();
    _error = null;
    notifyListeners();
  }

  Future<void> _resolveInstallerFile({String? customFilePath}) async {
    if (customFilePath != null && customFilePath.isNotEmpty) {
      await setCustomInstallerFile(customFilePath);
      if (_hostedFile != null) return;
    }
    if (_hostedFile != null && await _hostedFile!.exists()) {
      _hostedFileSizeBytes = await _hostedFile!.length();
      return;
    }

    final info = await PlatformBridge.getOfflineInstallerInfo();
    if (info['ok'] == true) {
      final path = (info['sourcePath'] as String? ?? '').trim();
      if (path.isNotEmpty) {
        final f = File(path);
        if (await f.exists()) {
          _hostedFile = f;
          final rawName = (info['fileName'] as String? ?? 'MeshChat.apk').trim();
          _isApk = (info['isApk'] as bool?) ??
              path.toLowerCase().endsWith('.apk') ||
                  rawName.toLowerCase().endsWith('.apk');
          _hostedFileName = _isApk ? 'MeshChat.apk' : rawName;
          _versionName = (info['versionName'] as String? ?? '1.0.0').trim();
          _hostedFileSizeBytes =
              (info['sizeBytes'] as num?)?.toInt() ?? await f.length();
          return;
        }
      }
    }
  }

  Future<void> refreshNetworkInterfaces() async {
    final detected = <_RankedIp>[];
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in ifaces) {
        final ifaceLower = iface.name.toLowerCase();
        for (final addr in iface.addresses) {
          final ip = addr.address.trim();
          if (addr.isLoopback || ip.isEmpty || ip.startsWith('169.254.')) {
            continue;
          }
          var score = 10;
          if (ip == '10.42.0.1' ||
              ip == '192.168.43.1' ||
              ip == '192.168.49.1' ||
              ip == '192.168.137.1') {
            score = 100;
          } else if (ifaceLower.contains('ap') ||
              ifaceLower.contains('hotspot') ||
              ifaceLower.contains('swlan') ||
              ifaceLower.contains('p2p')) {
            score = 90;
          } else if (ifaceLower.contains('wlan') ||
              ifaceLower.contains('wi-fi') ||
              ifaceLower.contains('wifi') ||
              ifaceLower.contains('wlp')) {
            score = 75;
          } else if (ip.startsWith('192.168.') || ip.startsWith('10.')) {
            score = 50;
          }
          detected.add(_RankedIp(ip, score));
        }
      }
    } catch (_) {}

    detected.sort((a, b) => b.score.compareTo(a.score));
    final unique = <String>[];
    for (final item in detected) {
      if (!unique.contains(item.ip)) {
        unique.add(item.ip);
      }
    }

    // Include standard hotspot default fallback on desktop/mobile if nothing is active yet
    if (unique.isEmpty) {
      if (Platform.isLinux) {
        unique.add('10.42.0.1');
      } else if (Platform.isWindows) {
        unique.add('192.168.137.1');
      } else {
        unique.add('192.168.43.1');
      }
    } else if (Platform.isLinux && !unique.contains('10.42.0.1')) {
      unique.add('10.42.0.1');
    }

    _candidateIps = unique;
    if (!unique.contains(_selectedIp)) {
      _selectedIp = unique.first;
    }
    notifyListeners();
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final path = request.uri.path;
    final method = request.method.toUpperCase();
    final remoteIp = request.connectionInfo?.remoteAddress.address;

    try {
      if (path == '/favicon.ico') {
        request.response.statusCode = HttpStatus.noContent;
        await request.response.close();
        return;
      }

      if (path == '/' || path == '/index.html') {
        final html = _buildLandingHtml();
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.html;
        request.response.headers.set('Cache-Control', 'no-store');
        if (method != 'HEAD') {
          request.response.add(utf8.encode(html));
        }
        await request.response.close();
        return;
      }

      final normalizedPath = path.toLowerCase();
      if (normalizedPath == '/meshchat.apk' ||
          normalizedPath == '/download' ||
          normalizedPath == '/${_hostedFileName.toLowerCase()}') {
        final file = _hostedFile;
        if (file == null || !await file.exists()) {
          request.response.statusCode = HttpStatus.notFound;
          request.response.write('Installer file not found');
          await request.response.close();
          return;
        }

        final totalLen = await file.length();
        var start = 0;
        var end = totalLen - 1;
        var isRange = false;

        final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
        if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
          final spec = rangeHeader.substring(6).split(',').first.trim();
          final parts = spec.split('-');
          if (parts.length == 2) {
            final parsedStart = int.tryParse(parts[0].trim());
            final parsedEnd = int.tryParse(parts[1].trim());
            if (parsedStart != null) {
              start = parsedStart.clamp(0, totalLen > 0 ? totalLen - 1 : 0);
              if (parsedEnd != null && parsedEnd >= start) {
                end = parsedEnd.clamp(start, totalLen - 1);
              }
              isRange = true;
            }
          }
        }

        final contentLength = totalLen == 0 ? 0 : (end - start + 1);
        request.response.statusCode =
            isRange ? HttpStatus.partialContent : HttpStatus.ok;
        request.response.headers.set(
          HttpHeaders.contentTypeHeader,
          _isApk
              ? 'application/vnd.android.package-archive'
              : 'application/octet-stream',
        );
        request.response.headers.set(
          'Content-Disposition',
          'attachment; filename="$downloadRouteName"',
        );
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        request.response.headers.set(
          HttpHeaders.contentLengthHeader,
          contentLength.toString(),
        );
        if (isRange && totalLen > 0) {
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/$totalLen',
          );
        }
        request.response.headers.set('Cache-Control', 'no-store');

        if (method == 'HEAD' || totalLen == 0) {
          await request.response.close();
          return;
        }

        _activeTransfers++;
        _lastClientIp = remoteIp;
        notifyListeners();

        try {
          await request.response.addStream(file.openRead(start, end + 1));
          await request.response.flush();
          await request.response.close();
          if (!isRange || start == 0) {
            _downloadsCompleted++;
          }
        } finally {
          _activeTransfers = (_activeTransfers - 1).clamp(0, 999);
          notifyListeners();
        }
        return;
      }

      // Redirect any unknown path cleanly to landing page
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(HttpHeaders.locationHeader, '/');
      await request.response.close();
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  String _buildLandingHtml() {
    final sizeLabel = formatBytes(_hostedFileSizeBytes);
    final fileLabel = _isApk ? 'MeshChat.apk' : _hostedFileName;
    final buttonText = _isApk
        ? 'Download MeshChat APK ($sizeLabel)'
        : 'Download $fileLabel ($sizeLabel)';
    final installNote = _isApk
        ? '<li>Tap <strong>Download</strong> below and confirm if your browser asks to keep the APK.</li>'
            '<li>Open the downloaded <code>MeshChat.apk</code> and tap <strong>Install</strong> (allow "Install unknown apps" once if prompted).</li>'
        : '<li>Tap <strong>Download</strong> below to save <code>$fileLabel</code> to your device.</li>'
            '<li>Run the downloaded MeshChat installer offline with zero internet required.</li>';

    return '''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>MeshChat Offline Transfer</title>
<style>
  :root{color-scheme:light dark}
  body{margin:0;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;background:#0a1924;color:#eef6f4;display:flex;min-height:100vh;align-items:center;justify-content:center;padding:18px}
  .card{max-width:420px;width:100%;background:#112735;border:1px solid #1f4458;border-radius:20px;padding:24px;box-shadow:0 18px 40px rgba(0,0,0,.4)}
  .badge{display:inline-block;background:#0b6e5c;color:#fff;font-size:12px;font-weight:700;padding:5px 11px;border-radius:999px;letter-spacing:.4px}
  h1{margin:12px 0 6px;font-size:24px;line-height:1.2}
  p{margin:0 0 16px;color:#b8d0dc;font-size:14px;line-height:1.45}
  .meta{background:#0b1c27;border-radius:12px;padding:12px 14px;font-size:13px;color:#d6e9f2;margin-bottom:18px}
  .btn{display:block;width:100%;box-sizing:border-box;text-align:center;text-decoration:none;background:#10b981;color:#052e22;font-weight:800;font-size:16px;padding:15px 18px;border-radius:14px}
  ol{margin:18px 0 0;padding-left:20px;color:#b8d0dc;font-size:13px;line-height:1.55}
  code{background:#0b1c27;padding:2px 6px;border-radius:5px;color:#6ee7b7}
</style>
</head>
<body>
  <div class="card">
    <span class="badge">OFFLINE WI-FI TRANSFER • NO INTERNET</span>
    <h1>MeshChat</h1>
    <p>Encrypted Wi-Fi Direct, Bluetooth Mesh &amp; Emergency SOS communicator.</p>
    <div class="meta">
      <div><strong>Package:</strong> $fileLabel</div>
      <div><strong>Version:</strong> $_versionName &nbsp;•&nbsp; <strong>Size:</strong> $sizeLabel</div>
    </div>
    <a class="btn" href="/$downloadRouteName">$buttonText</a>
    <ol>$installNote</ol>
  </div>
</body>
</html>''';
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var val = bytes.toDouble();
    var idx = 0;
    while (val >= 1024 && idx < units.length - 1) {
      val /= 1024;
      idx++;
    }
    return '${val.toStringAsFixed(idx == 0 ? 0 : 1)} ${units[idx]}';
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    try {
      await s?.close(force: true);
    } catch (_) {}
    if (Platform.isAndroid) {
      await PlatformBridge.stopLocalOnlyHotspot();
    }
    _activeTransfers = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    final s = _server;
    _server = null;
    if (s != null) {
      unawaited(s.close(force: true));
    }
    if (Platform.isAndroid) {
      unawaited(PlatformBridge.stopLocalOnlyHotspot());
    }
    super.dispose();
  }
}

class _RankedIp {
  final String ip;
  final int score;
  const _RankedIp(this.ip, this.score);
}
