import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../network/platform_bridge.dart';

class _MorsePulse {
  final bool lit;
  final int units;
  const _MorsePulse(this.lit, this.units);
}

class SurvivalToolsService extends ChangeNotifier {
  static const Map<String, String> _morseMap = {
    'A': '.-',
    'B': '-...',
    'C': '-.-.',
    'D': '-..',
    'E': '.',
    'F': '..-.',
    'G': '--.',
    'H': '....',
    'I': '..',
    'J': '.---',
    'K': '-.-',
    'L': '.-..',
    'M': '--',
    'N': '-.',
    'O': '---',
    'P': '.--.',
    'Q': '--.-',
    'R': '.-.',
    'S': '...',
    'T': '-',
    'U': '..-',
    'V': '...-',
    'W': '.--',
    'X': '-..-',
    'Y': '-.--',
    'Z': '--..',
    '0': '-----',
    '1': '.----',
    '2': '..---',
    '3': '...--',
    '4': '....-',
    '5': '.....',
    '6': '-....',
    '7': '--...',
    '8': '---..',
    '9': '----.',
    '.': '.-.-.-',
    ',': '--..--',
    '?': '..--..',
    '!': '-.-.--',
    '/': '-..-.',
    '-': '-....-',
    ':': '---...',
  };

  bool _isMorseRunning = false;
  bool _isSosLoop = false;
  bool _screenFlashLit = false;
  bool _isWhistleRunning = false;
  bool _useHardwareTorch = true;
  int _unitMs = 170;
  int _morseRunId = 0;
  String _activeText = 'SOS';
  String _activeMorsePattern = '... --- ...';
  String? _statusMessage;

  bool get isMorseRunning => _isMorseRunning;
  bool get isSosLoop => _isSosLoop;
  bool get screenFlashLit => _screenFlashLit;
  bool get isWhistleRunning => _isWhistleRunning;
  bool get useHardwareTorch => _useHardwareTorch;
  int get unitMs => _unitMs;
  String get activeText => _activeText;
  String get activeMorsePattern => _activeMorsePattern;
  String? get statusMessage => _statusMessage;

  static String encodeToMorseString(String input) {
    final cleaned = input.trim().toUpperCase();
    if (cleaned.isEmpty) return '';
    final out = <String>[];
    for (final rune in cleaned.runes) {
      final ch = String.fromCharCode(rune);
      if (ch == ' ') {
        if (out.isNotEmpty && out.last != '/') {
          out.add('/');
        }
      } else {
        final code = _morseMap[ch];
        if (code != null) {
          out.add(code);
        }
      }
    }
    return out.join(' ');
  }

  void setUnitMs(int ms) {
    _unitMs = ms.clamp(100, 320);
    notifyListeners();
  }

  void setUseHardwareTorch(bool enabled) {
    _useHardwareTorch = enabled;
    if (!enabled && Platform.isAndroid) {
      unawaited(PlatformBridge.setTorchEnabled(false));
    }
    notifyListeners();
  }

  Future<void> toggleSosLoop() async {
    if (_isMorseRunning && _isSosLoop) {
      await stopMorse();
      return;
    }
    await transmitText('SOS', loop: true);
  }

  Future<void> transmitText(String text, {bool loop = false}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final pulses = _buildPulses(trimmed);
    if (pulses.isEmpty) {
      _statusMessage = 'Enter letters or numbers (A-Z, 0-9) for Morse code.';
      notifyListeners();
      return;
    }

    await stopMorse(silent: true);
    final runId = ++_morseRunId;
    _activeText = trimmed.toUpperCase();
    _activeMorsePattern = encodeToMorseString(trimmed);
    _isMorseRunning = true;
    _isSosLoop = loop && _activeText == 'SOS';
    _statusMessage = Platform.isAndroid && _useHardwareTorch
        ? 'Transmitting Morse ($_activeText) via Torch + Screen'
        : 'Transmitting Morse ($_activeText) via Screen Strobe';
    notifyListeners();

    unawaited(_runMorseLoop(runId, pulses, loop));
  }

  Future<void> _runMorseLoop(
    int runId,
    List<_MorsePulse> pulses,
    bool loop,
  ) async {
    bool hardwareFailed = false;
    try {
      do {
        for (final p in pulses) {
          if (_morseRunId != runId) return;
          _screenFlashLit = p.lit;
          notifyListeners();
          if (Platform.isAndroid && _useHardwareTorch && !hardwareFailed) {
            final ok = await PlatformBridge.setTorchEnabled(p.lit);
            if (!ok && p.lit) {
              hardwareFailed = true;
              _statusMessage =
                  'Camera torch unavailable; using screen strobe.';
              notifyListeners();
            }
          }
          await Future<void>.delayed(Duration(milliseconds: p.units * _unitMs));
        }
        if (loop && _morseRunId == runId) {
          _screenFlashLit = false;
          notifyListeners();
          if (Platform.isAndroid && _useHardwareTorch && !hardwareFailed) {
            await PlatformBridge.setTorchEnabled(false);
          }
          await Future<void>.delayed(Duration(milliseconds: 7 * _unitMs));
        }
      } while (loop && _morseRunId == runId);
    } finally {
      if (_morseRunId == runId) {
        await stopMorse();
      }
    }
  }

  List<_MorsePulse> _buildPulses(String text) {
    final pulses = <_MorsePulse>[];
    final words = text.trim().toUpperCase().split(RegExp(r'\s+'));
    for (int w = 0; w < words.length; w++) {
      final word = words[w];
      bool addedCharInWord = false;
      for (int c = 0; c < word.length; c++) {
        final code = _morseMap[word[c]];
        if (code == null) continue;
        if (addedCharInWord) {
          pulses.add(const _MorsePulse(false, 3)); // inter-character gap
        }
        addedCharInWord = true;
        for (int s = 0; s < code.length; s++) {
          if (s > 0) {
            pulses.add(const _MorsePulse(false, 1)); // intra-character gap
          }
          pulses.add(_MorsePulse(true, code[s] == '-' ? 3 : 1));
        }
      }
      if (w < words.length - 1 && addedCharInWord) {
        pulses.add(const _MorsePulse(false, 7)); // inter-word gap
      }
    }
    return pulses;
  }

  Future<void> stopMorse({bool silent = false}) async {
    _morseRunId++;
    _isMorseRunning = false;
    _isSosLoop = false;
    _screenFlashLit = false;
    if (!silent) {
      _statusMessage = null;
    }
    if (Platform.isAndroid) {
      await PlatformBridge.setTorchEnabled(false);
    }
    notifyListeners();
  }

  Future<void> toggleWhistle() async {
    if (_isWhistleRunning) {
      await stopWhistle();
      return;
    }
    _isWhistleRunning = true;
    _statusMessage = 'Acoustic Rescue Whistle (3.2-3.4 kHz) Active';
    notifyListeners();
    await PlatformBridge.startRescueWhistle();
  }

  Future<void> stopWhistle() async {
    _isWhistleRunning = false;
    if (!_isMorseRunning) {
      _statusMessage = null;
    }
    await PlatformBridge.stopRescueWhistle();
    notifyListeners();
  }

  Future<void> stopAll() async {
    await stopMorse(silent: true);
    await stopWhistle();
    _statusMessage = null;
    notifyListeners();
  }
}
