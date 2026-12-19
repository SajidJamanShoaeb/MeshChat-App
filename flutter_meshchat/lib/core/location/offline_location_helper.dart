import 'dart:convert';
import 'dart:math' as math;

class SharedLocationData {
  final double lat;
  final double lng;
  final double accuracy;
  final String label;

  const SharedLocationData({
    required this.lat,
    required this.lng,
    this.accuracy = 0.0,
    this.label = '',
  });
}

class OfflineLocationHelper {
  static const double _earthRadiusMeters = 6371000.0;

  static double _degToRad(double deg) => deg * (math.pi / 180.0);
  static double _radToDeg(double rad) => rad * (180.0 / math.pi);

  static bool isValidCoordinate(double? lat, double? lng) {
    if (lat == null || lng == null) return false;
    if (lat.isNaN || lng.isNaN || lat.isInfinite || lng.isInfinite) {
      return false;
    }
    if (lat.abs() > 90.0 || lng.abs() > 180.0) return false;
    if (lat.abs() < 0.0001 && lng.abs() < 0.0001) return false;
    return true;
  }

  /// Exact great-circle Haversine distance in meters between two coordinates.
  static double distanceMeters(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    if ((lat1 - lat2).abs() < 1e-8 && (lng1 - lng2).abs() < 1e-8) {
      return 0.0;
    }
    final dLat = _degToRad(lat2 - lat1);
    final dLng = _degToRad(lng2 - lng1);
    final a = (math.sin(dLat / 2) * math.sin(dLat / 2) +
            math.cos(_degToRad(lat1)) *
                math.cos(_degToRad(lat2)) *
                math.sin(dLng / 2) *
                math.sin(dLng / 2))
        .clamp(0.0, 1.0);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt((1.0 - a).clamp(0.0, 1.0)));
    return _earthRadiusMeters * c;
  }

  /// Stabilized display distance for nearby radar pins so < 3m stationary GPS
  /// jitter consistently reads 0m–2m between side-by-side devices.
  static double stabilizedDisplayDistanceMeters(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    final raw = distanceMeters(lat1, lng1, lat2, lng2);
    if (raw < 1.2) return 0.0;
    if (raw < 3.0) return raw.clamp(0.0, 2.0);
    return raw;
  }

  static String formatDistance(double meters) {
    if (meters < 1000) {
      return '${meters.round()} m';
    }
    if (meters < 10000) {
      return '${(meters / 1000).toStringAsFixed(2)} km';
    }
    return '${(meters / 1000).toStringAsFixed(1)} km';
  }

  /// Initial forward bearing in degrees [0, 360) clockwise from true North.
  static double initialBearingDegrees(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    final phi1 = _degToRad(lat1);
    final phi2 = _degToRad(lat2);
    final dLambda = _degToRad(lng2 - lng1);

    final y = math.sin(dLambda) * math.cos(phi2);
    final x = math.cos(phi1) * math.sin(phi2) -
        math.sin(phi1) * math.cos(phi2) * math.cos(dLambda);
    final theta = math.atan2(y, x);
    return (_radToDeg(theta) + 360.0) % 360.0;
  }

  static String cardinalDirection(double bearingDegrees) {
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    final idx = (((bearingDegrees % 360) + 360) % 360 / 45.0).round() % 8;
    return dirs[idx];
  }

  static String cardinalDirectionBilingual(double bearingDegrees) {
    const dirs = [
      'North (উত্তর)',
      'North-East (উত্তর-পূর্ব)',
      'East (পূর্ব)',
      'South-East (দক্ষিণ-পূর্ব)',
      'South (দক্ষিণ)',
      'South-West (দক্ষিণ-পশ্চিম)',
      'West (পশ্চিম)',
      'North-West (উত্তর-পশ্চিম)',
    ];
    final idx = (((bearingDegrees % 360) + 360) % 360 / 45.0).round() % 8;
    return dirs[idx];
  }

  /// Shortest angular distance between two headings in degrees [0, 180].
  static double angularDiffDegrees(double a, double b) {
    return (((a - b + 540.0) % 360.0) - 180.0).abs();
  }

  /// Circular low-pass filter handling 0°/360° wrap-around cleanly.
  static double smoothAngleDegrees(
    double? previous,
    double next, {
    double alpha = 0.24,
  }) {
    final normNext = ((next % 360.0) + 360.0) % 360.0;
    if (previous == null || previous.isNaN || previous.isInfinite) {
      return normNext;
    }
    final delta = ((normNext - previous + 540.0) % 360.0) - 180.0;
    return (((previous + alpha * delta) % 360.0) + 360.0) % 360.0;
  }

  static String encodeMetadata({
    required double lat,
    required double lng,
    double accuracy = 0.0,
    String label = '',
  }) {
    return jsonEncode({
      'lat': lat,
      'lng': lng,
      'accuracy': accuracy,
      'label': label,
    });
  }

  static SharedLocationData? parseMetadata(String? rawJson, {String? fallbackText}) {
    if (rawJson != null && rawJson.isNotEmpty) {
      try {
        final map = jsonDecode(rawJson);
        if (map is Map) {
          final lat = (map['lat'] as num?)?.toDouble();
          final lng = (map['lng'] as num?)?.toDouble();
          if (isValidCoordinate(lat, lng)) {
            return SharedLocationData(
              lat: lat!,
              lng: lng!,
              accuracy: (map['accuracy'] as num?)?.toDouble() ?? 0.0,
              label: (map['label'] as String?) ?? '',
            );
          }
        }
      } catch (_) {}
    }
    if (fallbackText != null && fallbackText.contains(',')) {
      final m = RegExp(r'(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)').firstMatch(fallbackText);
      if (m != null) {
        final lat = double.tryParse(m.group(1)!);
        final lng = double.tryParse(m.group(2)!);
        if (isValidCoordinate(lat, lng)) {
          return SharedLocationData(lat: lat!, lng: lng!);
        }
      }
    }
    return null;
  }

  static String formatAge(int timestampMs) {
    if (timestampMs <= 0) return 'just now';
    final diffSec =
        ((DateTime.now().millisecondsSinceEpoch - timestampMs) / 1000)
            .floor()
            .clamp(0, 9999999);
    if (diffSec < 5) return 'just now';
    if (diffSec < 60) return '${diffSec}s ago';
    final mins = diffSec ~/ 60;
    if (mins < 60) return '${mins}m ago';
    final hrs = mins ~/ 60;
    return '${hrs}h ago';
  }
}

class GpsSample {
  final double lat;
  final double lng;
  final double accuracy;
  final double speed;
  final int timestampMs;

  const GpsSample({
    required this.lat,
    required this.lng,
    required this.accuracy,
    required this.speed,
    required this.timestampMs,
  });
}

class SmoothedGpsResult {
  final double lat;
  final double lng;
  final double accuracy;
  final bool isCached;

  const SmoothedGpsResult({
    required this.lat,
    required this.lng,
    required this.accuracy,
    required this.isCached,
  });
}

/// Strict GPS validation and 3-point weighted moving average smoother.
/// Rejects (0,0), accuracy > 15m, and unrealistic speeds (> 40 m/s).
class GpsSmoothingFilter {
  static const double maxAccuracyMeters = 15.0;
  static const double maxSpeedMps = 40.0;

  final List<GpsSample> _window = [];
  SmoothedGpsResult? _lastValid;

  SmoothedGpsResult? get lastValid => _lastValid;

  void reset() {
    _window.clear();
    _lastValid = null;
  }

  /// Validates and smooths a raw sample. When accuracy degrades (> 15m) or speed
  /// spikes (> 40 m/s), returns the last known valid coordinate with `isCached = true`.
  SmoothedGpsResult? ingest({
    required double lat,
    required double lng,
    required double accuracy,
    required double speed,
    required int timestampMs,
    bool incomingCached = false,
  }) {
    final validCoord = OfflineLocationHelper.isValidCoordinate(lat, lng);
    if (!validCoord) {
      return _cachedFallback();
    }
    if (incomingCached ||
        accuracy.isNaN ||
        accuracy.isInfinite ||
        accuracy <= 0.0 ||
        accuracy > maxAccuracyMeters) {
      return _cachedFallback();
    }
    if (speed.isFinite && speed.abs() > maxSpeedMps) {
      return _cachedFallback();
    }

    if (_window.isNotEmpty) {
      final prev = _window.last;
      final dtMs = timestampMs - prev.timestampMs;
      if (dtMs >= 250 && dtMs <= 120000) {
        final dist = OfflineLocationHelper.distanceMeters(
          prev.lat,
          prev.lng,
          lat,
          lng,
        );
        final computedSpeed = dist / (dtMs / 1000.0);
        if (computedSpeed > maxSpeedMps) {
          return _cachedFallback();
        }
      }
    }

    _window.add(
      GpsSample(
        lat: lat,
        lng: lng,
        accuracy: accuracy,
        speed: speed.isFinite ? speed : 0.0,
        timestampMs: timestampMs,
      ),
    );
    if (_window.length > 3) {
      _window.removeAt(0);
    }

    double sumLat = 0.0;
    double sumLng = 0.0;
    double sumAcc = 0.0;
    final List<double> weights;
    if (_window.length == 1) {
      weights = const [1.0];
    } else if (_window.length == 2) {
      weights = const [0.35, 0.65];
    } else {
      weights = const [0.2, 0.3, 0.5];
    }

    for (var i = 0; i < _window.length; i++) {
      final w = weights[i];
      sumLat += _window[i].lat * w;
      sumLng += _window[i].lng * w;
      sumAcc += _window[i].accuracy * w;
    }

    final smoothed = SmoothedGpsResult(
      lat: sumLat,
      lng: sumLng,
      accuracy: sumAcc,
      isCached: false,
    );
    _lastValid = smoothed;
    return smoothed;
  }

  SmoothedGpsResult? _cachedFallback() {
    final prev = _lastValid;
    if (prev == null) return null;
    return SmoothedGpsResult(
      lat: prev.lat,
      lng: prev.lng,
      accuracy: prev.accuracy,
      isCached: true,
    );
  }
}
