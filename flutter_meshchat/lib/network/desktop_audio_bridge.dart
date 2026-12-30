import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

// ---------------------------------------------------------------------------
// Win32 winmm.dll FFI Structs & Bindings (only resolved at runtime on Windows)
// ---------------------------------------------------------------------------

final class _WaveFormatEx extends ffi.Struct {
  @ffi.Uint16()
  external int wFormatTag;
  @ffi.Uint16()
  external int nChannels;
  @ffi.Uint32()
  external int nSamplesPerSec;
  @ffi.Uint32()
  external int nAvgBytesPerSec;
  @ffi.Uint16()
  external int nBlockAlign;
  @ffi.Uint16()
  external int wBitsPerSample;
  @ffi.Uint16()
  external int cbSize;
}

final class _WaveHdr extends ffi.Struct {
  external ffi.Pointer<ffi.Uint8> lpData;
  @ffi.Uint32()
  external int dwBufferLength;
  @ffi.Uint32()
  external int dwBytesRecorded;
  @ffi.IntPtr()
  external int dwUser;
  @ffi.Uint32()
  external int dwFlags;
  @ffi.Uint32()
  external int dwLoops;
  external ffi.Pointer<ffi.Void> lpNext;
  @ffi.IntPtr()
  external int reserved;
}

typedef _WaveOutOpenNative = ffi.Uint32 Function(
  ffi.Pointer<ffi.IntPtr> phwo,
  ffi.Uint32 uDeviceId,
  ffi.Pointer<_WaveFormatEx> pwfx,
  ffi.IntPtr dwCallback,
  ffi.IntPtr dwInstance,
  ffi.Uint32 fdwOpen,
);
typedef _WaveOutOpenDart = int Function(
  ffi.Pointer<ffi.IntPtr> phwo,
  int uDeviceId,
  ffi.Pointer<_WaveFormatEx> pwfx,
  int dwCallback,
  int dwInstance,
  int fdwOpen,
);

typedef _WaveHandleHdrNative = ffi.Uint32 Function(
  ffi.IntPtr handle,
  ffi.Pointer<_WaveHdr> pwh,
  ffi.Uint32 cbwh,
);
typedef _WaveHandleHdrDart = int Function(
  int handle,
  ffi.Pointer<_WaveHdr> pwh,
  int cbwh,
);

typedef _WaveHandleOnlyNative = ffi.Uint32 Function(ffi.IntPtr handle);
typedef _WaveHandleOnlyDart = int Function(int handle);

typedef _WaveInOpenNative = ffi.Uint32 Function(
  ffi.Pointer<ffi.IntPtr> phwi,
  ffi.Uint32 uDeviceId,
  ffi.Pointer<_WaveFormatEx> pwfx,
  ffi.IntPtr dwCallback,
  ffi.IntPtr dwInstance,
  ffi.Uint32 fdwOpen,
);
typedef _WaveInOpenDart = int Function(
  ffi.Pointer<ffi.IntPtr> phwi,
  int uDeviceId,
  ffi.Pointer<_WaveFormatEx> pwfx,
  int dwCallback,
  int dwInstance,
  int fdwOpen,
);

class _WinMmAudio {
  static const int _waveMapper = 0xFFFFFFFF;
  static const int _whdrDone = 0x00000001;
  static const int _whdrPrepared = 0x00000002;
  static const int _frameBytes = 640; // 20ms @ 16kHz 16-bit mono
  static const int _outBufCount = 3; // max 60ms hardware playback queue
  static const int _inBufCount = 8;

  ffi.DynamicLibrary? _winmm;
  late _WaveOutOpenDart _waveOutOpen;
  late _WaveHandleHdrDart _waveOutPrepareHeader;
  late _WaveHandleHdrDart _waveOutWrite;
  late _WaveHandleHdrDart _waveOutUnprepareHeader;
  late _WaveHandleOnlyDart _waveOutReset;
  late _WaveHandleOnlyDart _waveOutClose;

  late _WaveInOpenDart _waveInOpen;
  late _WaveHandleHdrDart _waveInPrepareHeader;
  late _WaveHandleHdrDart _waveInAddBuffer;
  late _WaveHandleHdrDart _waveInUnprepareHeader;
  late _WaveHandleOnlyDart _waveInStart;
  late _WaveHandleOnlyDart _waveInReset;
  late _WaveHandleOnlyDart _waveInClose;

  int _hWaveOut = 0;
  final List<ffi.Pointer<_WaveHdr>> _outHdrs = [];
  int _outIdx = 0;

  int _hWaveIn = 0;
  final List<ffi.Pointer<_WaveHdr>> _inHdrs = [];
  Timer? _inPollTimer;

  bool _ensureLoaded() {
    if (_winmm != null) return true;
    try {
      final lib = ffi.DynamicLibrary.open('winmm.dll');
      _waveOutOpen = lib
          .lookup<ffi.NativeFunction<_WaveOutOpenNative>>('waveOutOpen')
          .asFunction();
      _waveOutPrepareHeader = lib
          .lookup<ffi.NativeFunction<_WaveHandleHdrNative>>(
            'waveOutPrepareHeader',
          )
          .asFunction();
      _waveOutWrite = lib
          .lookup<ffi.NativeFunction<_WaveHandleHdrNative>>('waveOutWrite')
          .asFunction();
      _waveOutUnprepareHeader = lib
          .lookup<ffi.NativeFunction<_WaveHandleHdrNative>>(
            'waveOutUnprepareHeader',
          )
          .asFunction();
      _waveOutReset = lib
          .lookup<ffi.NativeFunction<_WaveHandleOnlyNative>>('waveOutReset')
          .asFunction();
      _waveOutClose = lib
          .lookup<ffi.NativeFunction<_WaveHandleOnlyNative>>('waveOutClose')
          .asFunction();

      _waveInOpen = lib
          .lookup<ffi.NativeFunction<_WaveInOpenNative>>('waveInOpen')
          .asFunction();
      _waveInPrepareHeader = lib
          .lookup<ffi.NativeFunction<_WaveHandleHdrNative>>(
            'waveInPrepareHeader',
          )
          .asFunction();
      _waveInAddBuffer = lib
          .lookup<ffi.NativeFunction<_WaveHandleHdrNative>>('waveInAddBuffer')
          .asFunction();
      _waveInUnprepareHeader = lib
          .lookup<ffi.NativeFunction<_WaveHandleHdrNative>>(
            'waveInUnprepareHeader',
          )
          .asFunction();
      _waveInStart = lib
          .lookup<ffi.NativeFunction<_WaveHandleOnlyNative>>('waveInStart')
          .asFunction();
      _waveInReset = lib
          .lookup<ffi.NativeFunction<_WaveHandleOnlyNative>>('waveInReset')
          .asFunction();
      _waveInClose = lib
          .lookup<ffi.NativeFunction<_WaveHandleOnlyNative>>('waveInClose')
          .asFunction();

      _winmm = lib;
      return true;
    } catch (e) {
      debugPrint('Windows winmm load error: $e');
      return false;
    }
  }

  ffi.Pointer<_WaveFormatEx> _allocPcmFormat(int sampleRate) {
    final fmt = calloc<_WaveFormatEx>();
    fmt.ref
      ..wFormatTag = 1
      ..nChannels = 1
      ..nSamplesPerSec = sampleRate
      ..wBitsPerSample = 16
      ..nBlockAlign = 2
      ..nAvgBytesPerSec = sampleRate * 2
      ..cbSize = 0;
    return fmt;
  }

  void startPlayer(int sampleRate) {
    stopPlayer();
    if (!_ensureLoaded()) return;

    final hPtr = calloc<ffi.IntPtr>();
    final fmt = _allocPcmFormat(sampleRate);
    try {
      final rc = _waveOutOpen(hPtr, _waveMapper, fmt, 0, 0, 0);
      if (rc != 0) {
        debugPrint('waveOutOpen failed: $rc');
        return;
      }
      _hWaveOut = hPtr.value;
      _outIdx = 0;

      for (var i = 0; i < _outBufCount; i++) {
        final hdr = calloc<_WaveHdr>();
        hdr.ref
          ..lpData = calloc<ffi.Uint8>(4096)
          ..dwBufferLength = 4096
          ..dwFlags = _whdrDone;
        _outHdrs.add(hdr);
      }
    } finally {
      calloc.free(hPtr);
      calloc.free(fmt);
    }
  }

  void writePcm(Uint8List pcm) {
    if (_hWaveOut == 0 || _outHdrs.isEmpty || pcm.isEmpty) return;
    if (pcm.length > 4096) return;

    for (var attempt = 0; attempt < _outHdrs.length; attempt++) {
      final idx = (_outIdx + attempt) % _outHdrs.length;
      final hdr = _outHdrs[idx];
      final flags = hdr.ref.dwFlags;
      if ((flags & _whdrPrepared) != 0 && (flags & _whdrDone) == 0) {
        continue;
      }
      if ((flags & _whdrPrepared) != 0) {
        _waveOutUnprepareHeader(
          _hWaveOut,
          hdr,
          ffi.sizeOf<_WaveHdr>(),
        );
      }
      hdr.ref.lpData.asTypedList(pcm.length).setAll(0, pcm);
      hdr.ref
        ..dwBufferLength = pcm.length
        ..dwFlags = 0;

      if (_waveOutPrepareHeader(_hWaveOut, hdr, ffi.sizeOf<_WaveHdr>()) == 0) {
        _waveOutWrite(_hWaveOut, hdr, ffi.sizeOf<_WaveHdr>());
      }
      _outIdx = (idx + 1) % _outHdrs.length;
      return;
    }
  }

  void stopPlayer() {
    if (_hWaveOut != 0) {
      _waveOutReset(_hWaveOut);
      for (final hdr in _outHdrs) {
        if ((hdr.ref.dwFlags & _whdrPrepared) != 0) {
          _waveOutUnprepareHeader(_hWaveOut, hdr, ffi.sizeOf<_WaveHdr>());
        }
        calloc.free(hdr.ref.lpData);
        calloc.free(hdr);
      }
      _outHdrs.clear();
      _waveOutClose(_hWaveOut);
      _hWaveOut = 0;
    }
  }

  void startMic(int sampleRate, void Function(Uint8List frame) onFrame) {
    stopMic();
    if (!_ensureLoaded()) return;

    final hPtr = calloc<ffi.IntPtr>();
    final fmt = _allocPcmFormat(sampleRate);
    try {
      final rc = _waveInOpen(hPtr, _waveMapper, fmt, 0, 0, 0);
      if (rc != 0) {
        debugPrint('waveInOpen failed: $rc');
        return;
      }
      _hWaveIn = hPtr.value;

      for (var i = 0; i < _inBufCount; i++) {
        final hdr = calloc<_WaveHdr>();
        hdr.ref
          ..lpData = calloc<ffi.Uint8>(_frameBytes)
          ..dwBufferLength = _frameBytes
          ..dwBytesRecorded = 0
          ..dwFlags = 0;
        _waveInPrepareHeader(_hWaveIn, hdr, ffi.sizeOf<_WaveHdr>());
        _waveInAddBuffer(_hWaveIn, hdr, ffi.sizeOf<_WaveHdr>());
        _inHdrs.add(hdr);
      }
      _waveInStart(_hWaveIn);

      _inPollTimer = Timer.periodic(const Duration(milliseconds: 10), (_) {
        if (_hWaveIn == 0) return;
        for (final hdr in _inHdrs) {
          if ((hdr.ref.dwFlags & _whdrDone) != 0) {
            final recorded = hdr.ref.dwBytesRecorded;
            if (recorded > 0) {
              final bytes = Uint8List.fromList(
                hdr.ref.lpData.asTypedList(recorded),
              );
              onFrame(bytes);
            }
            _waveInUnprepareHeader(_hWaveIn, hdr, ffi.sizeOf<_WaveHdr>());
            hdr.ref
              ..dwBytesRecorded = 0
              ..dwFlags = 0;
            _waveInPrepareHeader(_hWaveIn, hdr, ffi.sizeOf<_WaveHdr>());
            _waveInAddBuffer(_hWaveIn, hdr, ffi.sizeOf<_WaveHdr>());
          }
        }
      });
    } finally {
      calloc.free(hPtr);
      calloc.free(fmt);
    }
  }

  void stopMic() {
    _inPollTimer?.cancel();
    _inPollTimer = null;
    if (_hWaveIn != 0) {
      _waveInReset(_hWaveIn);
      for (final hdr in _inHdrs) {
        if ((hdr.ref.dwFlags & _whdrPrepared) != 0) {
          _waveInUnprepareHeader(_hWaveIn, hdr, ffi.sizeOf<_WaveHdr>());
        }
        calloc.free(hdr.ref.lpData);
        calloc.free(hdr);
      }
      _inHdrs.clear();
      _waveInClose(_hWaveIn);
      _hWaveIn = 0;
    }
  }
}

// ---------------------------------------------------------------------------
// Cross-Platform Desktop Audio Bridge (Linux CLI pipe + Windows WinMM FFI)
// ---------------------------------------------------------------------------

class DesktopAudioBridge {
  static final StreamController<Uint8List> _micCtrl =
      StreamController<Uint8List>.broadcast();

  static Process? _linuxRecProc;
  static Process? _linuxPlayProc;
  static StreamSubscription<List<int>>? _linuxRecSub;
  static final List<int> _linuxFrameAccum = [];

  static _WinMmAudio? _winAudio;

  static Stream<Uint8List> micPcmStream() => _micCtrl.stream;

  static Future<void> startMic({int sampleRate = 16000}) async {
    await stopMic();
    if (Platform.isWindows) {
      _winAudio ??= _WinMmAudio();
      _winAudio!.startMic(sampleRate, (frame) {
        if (!_micCtrl.isClosed) _micCtrl.add(frame);
      });
      return;
    }

    if (Platform.isLinux) {
      final cmd = await _pickLinuxCommand([
        (
          'parecord',
          [
            '--raw',
            '--format=s16le',
            '--rate=$sampleRate',
            '--channels=1',
            '--latency-msec=20',
          ],
        ),
        (
          'pw-record',
          ['--raw', '--format=s16', '--rate=$sampleRate', '--channels=1', '-'],
        ),
        (
          'arecord',
          ['-q', '-t', 'raw', '-f', 'S16_LE', '-r', '$sampleRate', '-c', '1', '-'],
        ),
      ]);
      if (cmd == null) {
        debugPrint('No Linux PCM capture utility found (parecord/pw-record/arecord).');
        return;
      }
      try {
        final proc = await Process.start(cmd.$1, cmd.$2);
        _linuxRecProc = proc;
        unawaited(proc.stderr.drain<void>().catchError((_) {}));
        _linuxFrameAccum.clear();
        _linuxRecSub = proc.stdout.listen(
          (chunk) {
            _linuxFrameAccum.addAll(chunk);
            while (_linuxFrameAccum.length >= 640) {
              final frame = Uint8List.fromList(_linuxFrameAccum.sublist(0, 640));
              _linuxFrameAccum.removeRange(0, 640);
              if (!_micCtrl.isClosed) _micCtrl.add(frame);
            }
          },
          onError: (_) {},
        );
      } catch (e) {
        debugPrint('Linux mic start failed (${cmd.$1}): $e');
      }
    }
  }

  static Future<void> stopMic() async {
    if (Platform.isWindows) {
      _winAudio?.stopMic();
      return;
    }
    await _linuxRecSub?.cancel();
    _linuxRecSub = null;
    _linuxFrameAccum.clear();
    try {
      _linuxRecProc?.kill(ProcessSignal.sigterm);
    } catch (_) {}
    _linuxRecProc = null;
  }

  static Future<void> startAudioPlayer({int sampleRate = 16000}) async {
    await stopAudioPlayer();
    if (Platform.isWindows) {
      _winAudio ??= _WinMmAudio();
      _winAudio!.startPlayer(sampleRate);
      return;
    }

    if (Platform.isLinux) {
      final cmd = await _pickLinuxCommand([
        (
          'pacat',
          [
            '--playback',
            '--raw',
            '--format=s16le',
            '--rate=$sampleRate',
            '--channels=1',
            '--latency-msec=25',
            '--process-time-msec=10',
          ],
        ),
        (
          'pw-play',
          ['--raw', '--format=s16', '--rate=$sampleRate', '--channels=1', '-'],
        ),
        (
          'aplay',
          [
            '-q',
            '-t',
            'raw',
            '-f',
            'S16_LE',
            '-r',
            '$sampleRate',
            '-c',
            '1',
            '--buffer-time=40000',
            '-',
          ],
        ),
      ]);
      if (cmd == null) {
        debugPrint('No Linux PCM player utility found (pacat/pw-play/aplay).');
        return;
      }
      try {
        final proc = await Process.start(cmd.$1, cmd.$2);
        unawaited(proc.stdout.drain<void>().catchError((_) {}));
        unawaited(proc.stderr.drain<void>().catchError((_) {}));
        _linuxPlayProc = proc;
      } catch (e) {
        debugPrint('Linux player start failed (${cmd.$1}): $e');
      }
    }
  }

  static Future<void> writeAudioPcm(Uint8List pcm) async {
    if (pcm.isEmpty) return;
    if (Platform.isWindows) {
      _winAudio?.writePcm(pcm);
      return;
    }
    if (Platform.isLinux) {
      final proc = _linuxPlayProc;
      if (proc == null) return;
      try {
        proc.stdin.add(pcm);
      } catch (_) {}
    }
  }

  static Future<void> stopAudioPlayer() async {
    if (Platform.isWindows) {
      _winAudio?.stopPlayer();
      return;
    }
    final proc = _linuxPlayProc;
    _linuxPlayProc = null;
    if (proc != null) {
      try {
        await proc.stdin.close().timeout(const Duration(milliseconds: 200));
      } catch (_) {}
      try {
        proc.kill(ProcessSignal.sigterm);
      } catch (_) {}
    }
  }

  static Future<(String, List<String>)?> _pickLinuxCommand(
    List<(String, List<String>)> candidates,
  ) async {
    for (final c in candidates) {
      try {
        final res = await Process.run('which', [c.$1])
            .timeout(const Duration(seconds: 1));
        if (res.exitCode == 0 && res.stdout.toString().trim().isNotEmpty) {
          return c;
        }
      } catch (_) {}
    }
    return null;
  }
}
