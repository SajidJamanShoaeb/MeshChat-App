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

  /// Exact great-circle Haversine distance in meters between two coordinates.
  static double distanceMeters(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    final dLat = _degToRad(lat2 - lat1);
    final dLng = _degToRad(lng2 - lng1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_degToRad(lat1)) *
            math.cos(_degToRad(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return _earthRadiusMeters * c;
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
          if (lat != null && lng != null) {
            return SharedLocationData(
              lat: lat,
              lng: lng,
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
        if (lat != null && lng != null) {
          return SharedLocationData(lat: lat, lng: lng);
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
