import 'package:flutter/material.dart';

class PeerTrustBadge extends StatelessWidget {
  final bool isVerified;
  final bool compact;

  const PeerTrustBadge({
    super.key,
    required this.isVerified,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = isVerified ? const Color(0xFF1B8E5A) : Colors.amber.shade800;
    final bgColor = isVerified
        ? const Color(0xFF1B8E5A).withValues(alpha: 0.14)
        : theme.colorScheme.surfaceContainerHighest;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 7,
        vertical: compact ? 1.5 : 2,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isVerified
              ? color.withValues(alpha: 0.45)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isVerified ? Icons.verified : Icons.person_search_outlined,
            size: compact ? 11 : 12,
            color: isVerified ? color : theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 3),
          Text(
            isVerified ? 'Verified' : 'Unknown / Nearby',
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: compact ? 9.5 : 10.5,
              fontWeight: FontWeight.w700,
              color: isVerified ? color : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class PeerIdentityTitle extends StatelessWidget {
  final String displayName;
  final String shortTag;
  final bool? isVerified;
  final TextStyle? style;
  final bool compactBadge;

  const PeerIdentityTitle({
    super.key,
    required this.displayName,
    required this.shortTag,
    this.isVerified,
    this.style,
    this.compactBadge = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseStyle = style ??
        theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600) ??
        const TextStyle(fontWeight: FontWeight.w600);
    final tagColor =
        baseStyle.color?.withValues(alpha: 0.72) ?? theme.colorScheme.onSurfaceVariant;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            displayName,
            style: baseStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (shortTag.isNotEmpty) ...[
          const SizedBox(width: 5),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '#$shortTag',
              style: theme.textTheme.labelSmall?.copyWith(
                fontFamily: 'monospace',
                fontSize: (baseStyle.fontSize ?? 14) * 0.76,
                fontWeight: FontWeight.w700,
                color: tagColor,
              ),
            ),
          ),
        ],
        if (isVerified != null) ...[
          const SizedBox(width: 6),
          PeerTrustBadge(isVerified: isVerified!, compact: compactBadge),
        ],
      ],
    );
  }
}
