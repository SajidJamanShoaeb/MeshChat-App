import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';

import '../core/media/image_compression_service.dart';
import '../network/platform_bridge.dart';

class RecordedVoiceNote {
  final String filePath;
  final int durationMs;
  final int fileSizeBytes;
  final List<double> waveform;

  const RecordedVoiceNote({
    required this.filePath,
    required this.durationMs,
    required this.fileSizeBytes,
    required this.waveform,
  });
}

class VoiceNoteService extends ChangeNotifier {
  static const int _recordInRate = 16000;
  static const int _savedSampleRate = 8000;
  static const int _playOutRate = 16000;
  static const int _maxRecordMs = 120000;

  bool _isRecording = false;
  bool get isRecording => _isRecording;

  int _recordDurationMs = 0;
  int get recordDurationMs => _recordDurationMs;

  final List<double> _recordPeaks = [];
  List<double> get recordPeaks => List.unmodifiable(_recordPeaks);

  final BytesBuilder _recordPcm8k = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? _micSub;
  Timer? _recordTimer;
  DateTime? _recordStartAt;

  // Playback state
  String? _playingMessageId;
  String? get playingMessageId => _playingMessageId;

  bool _isPlaying = false;
  bool get isPlaying => _isPlaying;

  double _playbackSpeed = 1.0;
  double get playbackSpeed => _playbackSpeed;

  int _playbackPositionMs = 0;
  int get playbackPositionMs => _playbackPositionMs;

  int _playbackTotalMs = 0;
  int get playbackTotalMs => _playbackTotalMs;

  double get playbackProgress =>
      _playbackTotalMs > 0 ? (_playbackPositionMs / _playbackTotalMs).clamp(0.0, 1.0) : 0.0;

  Int16List? _loadedSamples;
  int _loadedSampleRate = _savedSampleRate;
  double _srcSampleCursor = 0.0;
  Timer? _playTimer;

  Future<bool> startRecording() async {
    if (_isRecording) return true;
    await stopPlayback();

    final hasMic = await PlatformBridge.requestMicrophonePermission();
    if (!hasMic) return false;

    _recordPcm8k.clear();
    _recordPeaks.clear();
    _recordDurationMs = 0;
    _recordStartAt = DateTime.now();
    _isRecording = true;
    notifyListeners();

    await _micSub?.cancel();
    _micSub = PlatformBridge.micPcmStream().listen((chunk) {
      if (!_isRecording || chunk.length < 4) return;
      final down = _downsample16kTo8k(chunk);
      _recordPcm8k.add(down.pcmBytes);
      if (_recordPeaks.length >= 44) {
        _recordPeaks.removeAt(0);
      }
      _recordPeaks.add(down.peak);
    });

    await PlatformBridge.startMic(sampleRate: _recordInRate);

    _recordTimer?.cancel();
    _recordTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!_isRecording || _recordStartAt == null) return;
      _recordDurationMs = DateTime.now().difference(_recordStartAt!).inMilliseconds;
      notifyListeners();
      if (_recordDurationMs >= _maxRecordMs) {
        unawaited(stopAndSaveRecording());
      }
    });
    return true;
  }

  Future<void> cancelRecording() async {
    if (!_isRecording) return;
    _isRecording = false;
    _recordTimer?.cancel();
    _recordTimer = null;
    await _micSub?.cancel();
    _micSub = null;
    await PlatformBridge.stopMic();
    _recordPcm8k.clear();
    _recordPeaks.clear();
    _recordDurationMs = 0;
    notifyListeners();
  }

  Future<RecordedVoiceNote?> stopAndSaveRecording() async {
    if (!_isRecording) return null;
    _isRecording = false;
    _recordTimer?.cancel();
    _recordTimer = null;
    await _micSub?.cancel();
    _micSub = null;
    await PlatformBridge.stopMic();

    final rawPcm = _recordPcm8k.takeBytes();
    final peaksCopy = List<double>.from(_recordPeaks);
    final elapsedMs = _recordStartAt != null
        ? DateTime.now().difference(_recordStartAt!).inMilliseconds
        : _recordDurationMs;
    _recordDurationMs = 0;
    _recordPeaks.clear();
    notifyListeners();

    // Ignore ultra-short accidental taps (< 450ms or tiny buffer)
    if (elapsedMs < 450 || rawPcm.length < 3200) {
      return null;
    }

    final exactDurationMs = ((rawPcm.length / (_savedSampleRate * 2)) * 1000).round();
    final wavBytes = _wrapWavHeader(rawPcm, sampleRate: _savedSampleRate);
    final recId = 'rec_${DateTime.now().millisecondsSinceEpoch}';
    final outPath = await ImageCompressionService.voiceNotePath(messageId: recId);
    final outFile = File(outPath);
    await outFile.writeAsBytes(wavBytes, flush: true);

    return RecordedVoiceNote(
      filePath: outPath,
      durationMs: exactDurationMs > 0 ? exactDurationMs : elapsedMs,
      fileSizeBytes: wavBytes.length,
      waveform: peaksCopy.isNotEmpty ? peaksCopy : [0.3, 0.5, 0.7, 0.4, 0.6],
    );
  }

  void cycleSpeed() {
    if (_playbackSpeed < 1.25) {
      _playbackSpeed = 1.5;
    } else if (_playbackSpeed < 1.75) {
      _playbackSpeed = 2.0;
    } else {
      _playbackSpeed = 1.0;
    }
    notifyListeners();
  }

  Future<void> togglePlay({
    required String messageId,
    required String filePath,
  }) async {
    if (_isRecording) return;
    if (_playingMessageId == messageId && _isPlaying) {
      await _pausePlayback();
      return;
    }
    if (_playingMessageId == messageId && !_isPlaying && _loadedSamples != null) {
      await _resumePlayback();
      return;
    }

    await stopPlayback();
    final parsed = await _loadWavSamples(filePath);
    if (parsed == null || parsed.samples.isEmpty) return;

    _playingMessageId = messageId;
    _loadedSamples = parsed.samples;
    _loadedSampleRate = parsed.sampleRate;
    _srcSampleCursor = 0.0;
    _playbackTotalMs = ((parsed.samples.length / parsed.sampleRate) * 1000).round();
    _playbackPositionMs = 0;

    await _resumePlayback();
  }

  Future<void> seekToRatio(double ratio) async {
    final samples = _loadedSamples;
    if (samples == null || samples.isEmpty) return;
    final clamped = ratio.clamp(0.0, 0.99);
    _srcSampleCursor = clamped * samples.length;
    _playbackPositionMs = ((_srcSampleCursor / _loadedSampleRate) * 1000).round();
    notifyListeners();
  }

  Future<void> _resumePlayback() async {
    final samples = _loadedSamples;
    if (samples == null || samples.isEmpty) return;
    _isPlaying = true;
    notifyListeners();

    await PlatformBridge.startAudioPlayer(sampleRate: _playOutRate);
    await PlatformBridge.setSpeakerphone(true);

    const outChunkSamples = 320; // 20ms @ 16kHz -> 640 bytes
    _playTimer?.cancel();
    _playTimer = Timer.periodic(const Duration(milliseconds: 20), (_) {
      if (!_isPlaying || _loadedSamples == null) return;
      final buf = _loadedSamples!;
      final step = (_loadedSampleRate / _playOutRate) * _playbackSpeed;

      if (_srcSampleCursor >= buf.length - 1) {
        unawaited(stopPlayback());
        return;
      }

      final outBytes = ByteData(outChunkSamples * 2);
      for (var i = 0; i < outChunkSamples; i++) {
        final idx = _srcSampleCursor.floor();
        if (idx >= buf.length - 1) {
          outBytes.setInt16(i * 2, 0, Endian.little);
        } else {
          final frac = _srcSampleCursor - idx;
          final s0 = buf[idx].toDouble();
          final s1 = buf[idx + 1].toDouble();
          final interp = (s0 + (s1 - s0) * frac).round().clamp(-32767, 32767);
          outBytes.setInt16(i * 2, interp, Endian.little);
          _srcSampleCursor += step;
        }
      }

      unawaited(PlatformBridge.writeAudioPcm(outBytes.buffer.asUint8List()));
      _playbackPositionMs =
          ((_srcSampleCursor / _loadedSampleRate) * 1000).round().clamp(0, _playbackTotalMs);
      notifyListeners();

      if (_srcSampleCursor >= buf.length - 1) {
        unawaited(stopPlayback());
      }
    });
  }

  Future<void> _pausePlayback() async {
    _isPlaying = false;
    _playTimer?.cancel();
    _playTimer = null;
    await PlatformBridge.stopAudioPlayer();
    notifyListeners();
  }

  Future<void> stopPlayback() async {
    final hadPlayer = _isPlaying || _playingMessageId != null;
    _isPlaying = false;
    _playTimer?.cancel();
    _playTimer = null;
    _loadedSamples = null;
    _srcSampleCursor = 0.0;
    _playingMessageId = null;
    _playbackPositionMs = 0;
    _playbackTotalMs = 0;
    if (hadPlayer) {
      await PlatformBridge.stopAudioPlayer();
      notifyListeners();
    }
  }

  ({Uint8List pcmBytes, double peak}) _downsample16kTo8k(Uint8List inBytes) {
    final inBd = ByteData.sublistView(inBytes);
    final inSamples = inBytes.length ~/ 2;
    final outSamples = inSamples ~/ 2;
    final outBd = ByteData(outSamples * 2);
    var maxAbs = 0;

    for (var i = 0; i < outSamples; i++) {
      final s0 = inBd.getInt16(i * 4, Endian.little);
      final s1 = inBd.getInt16(i * 4 + 2, Endian.little);
      final avg = ((s0 + s1) ~/ 2).clamp(-32767, 32767);
      outBd.setInt16(i * 2, avg, Endian.little);
      final a = avg.abs();
      if (a > maxAbs) maxAbs = a;
    }

    final normPeak = math.max(0.08, math.min(1.0, maxAbs / 14000.0));
    return (pcmBytes: outBd.buffer.asUint8List(), peak: normPeak);
  }

  Uint8List _wrapWavHeader(Uint8List pcmBytes, {required int sampleRate}) {
    final totalDataLen = pcmBytes.length;
    final totalFileLen = 36 + totalDataLen;
    final header = ByteData(44);
    // "RIFF"
    header.setUint8(0, 0x52);
    header.setUint8(1, 0x49);
    header.setUint8(2, 0x46);
    header.setUint8(3, 0x46);
    header.setUint32(4, totalFileLen, Endian.little);
    // "WAVE"
    header.setUint8(8, 0x57);
    header.setUint8(9, 0x41);
    header.setUint8(10, 0x56);
    header.setUint8(11, 0x45);
    // "fmt "
    header.setUint8(12, 0x66);
    header.setUint8(13, 0x6d);
    header.setUint8(14, 0x74);
    header.setUint8(15, 0x20);
    header.setUint32(16, 16, Endian.little); // PCM subchunk size
    header.setUint16(20, 1, Endian.little); // PCM format
    header.setUint16(22, 1, Endian.little); // Mono
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, sampleRate * 2, Endian.little); // ByteRate
    header.setUint16(32, 2, Endian.little); // BlockAlign
    header.setUint16(34, 16, Endian.little); // BitsPerSample
    // "data"
    header.setUint8(36, 0x64);
    header.setUint8(37, 0x61);
    header.setUint8(38, 0x74);
    header.setUint8(39, 0x61);
    header.setUint32(40, totalDataLen, Endian.little);

    final combined = Uint8List(44 + totalDataLen);
    combined.setRange(0, 44, header.buffer.asUint8List());
    combined.setRange(44, combined.length, pcmBytes);
    return combined;
  }

  Future<({Int16List samples, int sampleRate})?> _loadWavSamples(String filePath) async {
    try {
      final f = File(filePath);
      if (!await f.exists()) return null;
      final bytes = await f.readAsBytes();
      if (bytes.length < 44) return null;

      final bd = ByteData.sublistView(bytes);
      var sampleRate = _savedSampleRate;
      var dataOffset = 44;
      var dataSize = bytes.length - 44;

      if (bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46) {
        var offset = 12;
        while (offset + 8 <= bytes.length) {
          final id = String.fromCharCodes(bytes.sublist(offset, offset + 4));
          final size = bd.getUint32(offset + 4, Endian.little);
          if (id == 'fmt ' && offset + 16 <= bytes.length) {
            sampleRate = bd.getUint32(offset + 12, Endian.little);
          } else if (id == 'data') {
            dataOffset = offset + 8;
            dataSize = math.min(size, bytes.length - dataOffset);
            break;
          }
          offset += 8 + size + (size % 2);
        }
      }

      if (dataSize < 2 || dataOffset >= bytes.length) return null;
      final sampleCount = dataSize ~/ 2;
      final out = Int16List(sampleCount);
      for (var i = 0; i < sampleCount; i++) {
        out[i] = bd.getInt16(dataOffset + i * 2, Endian.little);
      }
      return (samples: out, sampleRate: sampleRate > 0 ? sampleRate : _savedSampleRate);
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    unawaited(cancelRecording());
    unawaited(stopPlayback());
    super.dispose();
  }
}
