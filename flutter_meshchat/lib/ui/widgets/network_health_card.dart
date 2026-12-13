import 'package:flutter/material.dart';

import '../../services/network_health_service.dart';
import '../../state/app_controller.dart';

class NetworkHealthCard extends StatefulWidget {
  final AppController controller;
  final bool initiallyExpanded;

  const NetworkHealthCard({
    super.key,
    required this.controller,
    this.initiallyExpanded = true,
  });

  @override
  State<NetworkHealthCard> createState() => _NetworkHealthCardState();
}

class _NetworkHealthCardState extends State<NetworkHealthCard> {
  NetworkHealthReport? _report;
  bool _loading = true;
  String? _fixingId;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (mounted) {
      setState(() => _loading = true);
    }
    final report = await NetworkHealthService.runDiagnostics(widget.controller);
    if (!mounted) return;
    setState(() {
      _report = report;
      _loading = false;
    });
  }

  Future<void> _fix(HealthCheckItem item) async {
    setState(() => _fixingId = item.id.name);
    try {
      await NetworkHealthService.fixItem(widget.controller, item.id);
    } finally {
      if (mounted) {
        setState(() => _fixingId = null);
        await _refresh();
      }
    }
  }

  IconData _iconFor(HealthCheckId id) {
    return switch (id) {
      HealthCheckId.bluetooth => Icons.bluetooth,
      HealthCheckId.wifiDirect => Icons.wifi_tethering,
      HealthCheckId.gpsLock => Icons.gps_fixed,
      HealthCheckId.notifications => Icons.notifications_active_outlined,
      HealthCheckId.socketPorts => Icons.lan_outlined,
      HealthCheckId.batteryOptimization => Icons.battery_saver,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final report = _report;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  report == null
                      ? Icons.health_and_safety_outlined
                      : (report.allHealthy
                          ? Icons.verified_user
                          : Icons.health_and_safety),
                  color: report == null
                      ? theme.colorScheme.primary
                      : (report.allHealthy
                          ? Colors.green.shade600
                          : Colors.orange.shade700),
                  size: 22,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Diagnostics / Health Check',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (report != null)
                        Text(
                          report.allHealthy
                              ? 'All ${report.totalCount} systems healthy & ready for off-grid mesh'
                              : '${report.passedCount}/${report.totalCount} checks passed — tap Fix on red items',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: report.allHealthy
                                ? Colors.green.shade700
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh Diagnostics',
                  onPressed: _loading ? null : _refresh,
                  icon: _loading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_loading && report == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (report != null)
              ...report.items.map((item) {
                final statusColor =
                    item.isOk ? const Color(0xFF16A34A) : const Color(0xFFDC2626);
                final busy = _fixingId == item.id.name;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: statusColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Icon(
                        _iconFor(item.id),
                        size: 18,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    item.title,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: statusColor.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    item.isOk ? 'OK' : 'ACTION',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: statusColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              item.detail,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!item.isOk && item.canFix) ...[
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          onPressed: busy ? null : () => _fix(item),
                          child: busy
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(item.fixLabel),
                        ),
                      ],
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
