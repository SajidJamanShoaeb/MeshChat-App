import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../state/app_controller.dart';

class AboutDeveloperCard extends StatelessWidget {
  final AppController controller;
  final bool isBengali;
  final bool compact;
  final VoidCallback? onOpenGuide;

  static const String appTitle =
      'MeshChat — Offline Mesh & Disaster Rescue Communicator';
  static const String developerName = 'SajidJamanShoaeb';
  static const String appVersion = '1.0.0+1';
  static const String copyrightNotice = '© 2026 SajidJamanShoaeb';

  const AboutDeveloperCard({
    super.key,
    required this.controller,
    this.isBengali = false,
    this.compact = false,
    this.onOpenGuide,
  });

  String get _platformLabel {
    if (Platform.isAndroid) return 'Android';
    if (Platform.isWindows) return 'Windows';
    if (Platform.isLinux) return 'Linux';
    if (Platform.isMacOS) return 'macOS';
    return Platform.operatingSystem;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final account = controller.account;
    final peerIdLabel = account != null
        ? '@${account.username} • #${account.shortTag}'
        : (isBengali ? 'লগইন করা নেই' : 'Not signed in');

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              scheme.primaryContainer.withValues(alpha: 0.55),
              scheme.secondaryContainer.withValues(alpha: 0.35),
              scheme.surface,
            ],
          ),
        ),
        padding: EdgeInsets.all(compact ? 14 : 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: compact ? 44 : 52,
                  height: compact ? 44 : 52,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        scheme.primary,
                        scheme.tertiary,
                      ],
                    ),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: scheme.primary.withValues(alpha: 0.25),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.hub_rounded,
                    color: scheme.onPrimary,
                    size: compact ? 24 : 28,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          isBengali ? 'ডেভেলপার ও অ্যাপ পরিচিতি' : 'ABOUT DEVELOPER',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        appTitle,
                        style: (compact
                                ? theme.textTheme.titleSmall
                                : theme.textTheme.titleMedium)
                            ?.copyWith(
                          fontWeight: FontWeight.w800,
                          height: 1.25,
                        ),
                      ),
                      if (isBengali) ...[
                        const SizedBox(height: 2),
                        Text(
                          'ইন্টারনেট ছাড়াই অফলাইন মেশ ও দুর্যোগ উদ্ধার যোগাযোগ ব্যবস্থা',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surface.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: scheme.primary.withValues(alpha: 0.30),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.verified_rounded,
                    color: scheme.primary,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isBengali
                              ? 'তৈরি ও ডেভেলপ করেছেন'
                              : 'Created & Developed by',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          developerName,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: scheme.primary,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.code_rounded,
                          size: 14,
                          color: scheme.onPrimaryContainer,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Creator',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _InfoPill(
                  icon: Icons.tag_rounded,
                  label: isBengali ? 'ভার্সন' : 'Version',
                  value: appVersion,
                ),
                _InfoPill(
                  icon: Platform.isAndroid
                      ? Icons.android_rounded
                      : (Platform.isWindows
                          ? Icons.desktop_windows_rounded
                          : Icons.computer_rounded),
                  label: isBengali ? 'প্ল্যাটফর্ম' : 'Platform',
                  value: _platformLabel,
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: account == null
                      ? null
                      : () async {
                          await Clipboard.setData(
                            ClipboardData(text: peerIdLabel),
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                isBengali
                                    ? 'লোকাল পিয়ার আইডি কপি হয়েছে: $peerIdLabel'
                                    : 'Copied local peer ID: $peerIdLabel',
                              ),
                            ),
                          );
                        },
                  child: _InfoPill(
                    icon: Icons.fingerprint_rounded,
                    label: isBengali ? 'লোকাল পিয়ার আইডি' : 'Local Peer ID',
                    value: peerIdLabel,
                    showCopyHint: account != null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(
                  Icons.copyright_rounded,
                  size: 14,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    copyrightNotice,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (onOpenGuide != null)
                  FilledButton.tonalIcon(
                    onPressed: onOpenGuide,
                    icon: const Icon(Icons.menu_book_rounded, size: 16),
                    label: Text(isBengali ? 'সাহায্য ও গাইড' : 'Help & Guide'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool showCopyHint;

  const _InfoPill({
    required this.icon,
    required this.label,
    required this.value,
    this.showCopyHint = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: scheme.primary),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              Text(
                value,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          if (showCopyHint) ...[
            const SizedBox(width: 6),
            Icon(
              Icons.copy_rounded,
              size: 13,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ],
      ),
    );
  }
}
