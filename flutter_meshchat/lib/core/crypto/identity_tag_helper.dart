import 'dart:convert';

/// Derives a collision-resistant, deterministic 4-character uppercase hex tag
/// (e.g. `4F2A`) synchronously from a peer's public key, device ID, or username.
class IdentityTagHelper {
  const IdentityTagHelper._();

  static String shortHexTag({
    String? publicKeyBase64,
    String? deviceId,
    String? username,
    String? tagHint,
  }) {
    final hint = (tagHint ?? '').trim().toUpperCase();
    if (hint.length == 4 && RegExp(r'^[0-9A-F]{4}$').hasMatch(hint)) {
      return hint;
    }

    final pub = (publicKeyBase64 ?? '').trim();
    final did = (deviceId ?? '').trim();
    final user = (username ?? '').trim().toLowerCase();

    final seed = pub.isNotEmpty
        ? 'pk:$pub'
        : did.isNotEmpty
            ? 'did:$did'
            : user.isNotEmpty
                ? 'u:$user'
                : '';

    if (seed.isEmpty) return '0000';

    // FNV-1a 32-bit mixed across UTF-8 bytes for fast synchronous UI tagging.
    var hash = 0x811c9dc5;
    final bytes = utf8.encode(seed);
    for (final b in bytes) {
      hash ^= b;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    final folded = ((hash >> 16) ^ hash) & 0xFFFF;
    return folded.toRadixString(16).toUpperCase().padLeft(4, '0');
  }

  static String formatTaggedName(
    String displayName, {
    required String tag,
  }) {
    final cleanName = displayName.trim();
    final cleanTag = tag.trim().toUpperCase();
    if (cleanTag.isEmpty) return cleanName;
    if (cleanName.isEmpty) return '#$cleanTag';
    if (cleanName.endsWith('#$cleanTag')) return cleanName;
    return '$cleanName #$cleanTag';
  }
}
