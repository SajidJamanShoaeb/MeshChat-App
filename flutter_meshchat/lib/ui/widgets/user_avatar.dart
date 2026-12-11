import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';

class UserAvatar extends StatelessWidget {
  final String displayName;
  final String avatarBase64;
  final double radius;
  final bool isOnline;
  final bool showStatusDot;
  final Color? backgroundColor;
  final Color? onlineDotColor;

  const UserAvatar({
    super.key,
    required this.displayName,
    this.avatarBase64 = '',
    this.radius = 20,
    this.isOnline = false,
    this.showStatusDot = false,
    this.backgroundColor,
    this.onlineDotColor,
  });

  static Uint8List? tryDecodeBytes(String raw) {
    if (raw.isEmpty) return null;
    try {
      return base64Decode(raw);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bytes = tryDecodeBytes(avatarBase64);
    final initial =
        displayName.isNotEmpty ? displayName[0].toUpperCase() : '?';

    final avatar = CircleAvatar(
      radius: radius,
      backgroundColor: backgroundColor ?? theme.colorScheme.primaryContainer,
      backgroundImage: bytes != null ? MemoryImage(bytes) : null,
      child: bytes == null
          ? Text(
              initial,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: radius * 0.85,
                color: theme.colorScheme.onPrimaryContainer,
              ),
            )
          : null,
    );

    if (!isOnline && !showStatusDot) return avatar;

    final dotSize = (radius * 0.58).clamp(10.0, 18.0);
    return Stack(
      children: [
        avatar,
        Positioned(
          right: 0,
          bottom: 0,
          child: Container(
            width: dotSize,
            height: dotSize,
            decoration: BoxDecoration(
              color: isOnline
                  ? (onlineDotColor ?? const Color(0xFF00C896))
                  : Colors.grey.shade500,
              shape: BoxShape.circle,
              border: Border.all(
                color: theme.colorScheme.surface,
                width: 2,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
