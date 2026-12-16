import 'package:flutter/material.dart';
import '../../network/wifi_mesh_engine.dart';
import '../../state/app_controller.dart';
import '../widgets/identity_badge.dart';
import '../widgets/user_avatar.dart';
import 'qr_friend_screen.dart';

class MeshMonitorScreen extends StatefulWidget {
  final AppController controller;
  const MeshMonitorScreen({super.key, required this.controller});

  @override
  State<MeshMonitorScreen> createState() => _MeshMonitorScreenState();
}

class _MeshMonitorScreenState extends State<MeshMonitorScreen> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _filterQuery = '';

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    final engine = controller.meshEngine;
    final allDiscovered = engine.discoveredPeers;
    final allRoutes = engine.activeRoutes;
    final q = _filterQuery.trim().toLowerCase();

    final discovered = q.isEmpty
        ? allDiscovered
        : allDiscovered
            .where(
              (d) =>
                  d.displayName.toLowerCase().contains(q) ||
                  d.username.toLowerCase().contains(q) ||
                  d.shortTag.toLowerCase().contains(q) ||
                  '#${d.shortTag.toLowerCase()}'.contains(q),
            )
            .toList();

    final routes = q.isEmpty
        ? allRoutes
        : allRoutes
            .where(
              (r) =>
                  r.displayName.toLowerCase().contains(q) ||
                  r.peerId.toLowerCase().contains(q) ||
                  r.shortTag.toLowerCase().contains(q) ||
                  '#${r.shortTag.toLowerCase()}'.contains(q),
            )
            .toList();

    final events = engine.recentEvents.take(30).toList();

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              engine.isRunning ? Icons.hub : Icons.hub_outlined,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                engine.statusBanner,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            IconButton.filledTonal(
                              tooltip: 'My QR & Scan Friend',
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        QrFriendScreen(controller: controller),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.qr_code_scanner),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: controller.scanMeshNow,
                              icon: const Icon(Icons.radar, size: 18),
                              label: const Text('Scan'),
                            ),
                            if (engine.isManualHotspotActive ||
                                engine.isWifiGroupOwner)
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor:
                                      theme.colorScheme.tertiaryContainer,
                                  foregroundColor:
                                      theme.colorScheme.onTertiaryContainer,
                                ),
                                onPressed: controller.stopManualOfflineHotspot,
                                icon: const Icon(
                                  Icons.portable_wifi_off,
                                  size: 18,
                                ),
                                label: const Text('Stop Offline Hotspot'),
                              )
                            else
                              OutlinedButton.icon(
                                onPressed: controller.startManualOfflineHotspot,
                                icon: const Icon(
                                  Icons.wifi_tethering,
                                  size: 18,
                                ),
                                label: const Text('Start Offline Hotspot'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Local IP: ${engine.localIp ?? "Not assigned"} (TCP ${engine.activeTcpPort} / UDP ${engine.activeUdpPort})  •  '
                          'Wi-Fi Mode: ${engine.isManualHotspotActive || engine.isWifiGroupOwner ? "Offline Hotspot Active" : (engine.isConnectedToRegularWifi ? "Existing Wi-Fi LAN (Internet Safe)" : "Standby / BLE Ready")}\n'
                          'Routes: ${allRoutes.length}  •  '
                          'Packets Relayed: ${engine.packetsRelayed}  •  '
                          'Max Hops: ${controller.settings.isUnlimitedHops ? "Unlimited" : "${controller.settings.hopLimit}"}\n'
                          'Relay Queue: ${engine.queuedRelayCount} (${engine.effectiveRelayRateCapPerSec} pkt/s ${engine.isDeviceScreenOn ? "Screen ON" : "Idle Boost"})  •  '
                          'BLE PHY: ${engine.blePhyLabel}'
                          '${engine.wifiAwareActive ? "  •  Wi-Fi Aware NAN Active" : ""}\n'
                          'Thermal Guard: ${engine.thermalTempC > 0 ? "${engine.thermalTempC.toStringAsFixed(1)}°C" : "Cool"}'
                          '${engine.isThermalThrottled ? " (OVERHEAT COOLING • Bulk Relay Paused)" : " (Normal)"}  •  '
                          'Battery Budget: ${engine.dailyBatteryUsedPct.toStringAsFixed(1)}/${WifiMeshEngine.dailyBatteryBudgetLimitPct.toInt()}%/day'
                          '${engine.isBatteryBudgetExhausted ? " (CAP REACHED)" : (engine.isLowBatteryBulkPaused ? " (<20% Bulk Paused)" : "")}\n'
                          '50 MB Segment Relay: ${engine.isMediaRelayCooldownActive ? "Resting ${engine.mediaRelayCooldownSecondsRemaining}s (Neighbor Continuing)" : "Ready (${engine.relayedMediaBurstMb}/50 MB)"}'
                          '${engine.legacyRangeBoosterActive ? "\nLegacy 100m+ Range Booster Active (20s pulse)" : ""}\n'
                          'Cluster Clients: ${engine.connectedWifiClusterClientCount}/${WifiMeshEngine.maxClusterClients}'
                          '${engine.isWifiClusterFull ? " (FULL • Secondary Bridge Active)" : ""}  •  '
                          'Bridge: ${engine.clusterBridgeModeLabel}\n'
                          'Presence Interval: ${engine.adaptivePresenceIntervalSec}s  •  '
                          'Seen LRU: ${engine.seenPacketCacheSize}/${engine.seenPacketCacheCapacity} (5m TTL)',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _filterCtrl,
                  onChanged: (v) => setState(() => _filterQuery = v),
                  decoration: InputDecoration(
                    hintText: 'Filter crowd nodes & routes (name, @id, #tag)...',
                    isDense: true,
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _filterQuery.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear filter',
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () {
                              _filterCtrl.clear();
                              setState(() => _filterQuery = '');
                            },
                          )
                        : null,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Discovered Nodes (${discovered.length}) — Unified Wi-Fi & BLE',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
        if (discovered.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: Card(
                child: ListTile(
                  leading: const Icon(Icons.wifi_find),
                  title: Text(
                    q.isNotEmpty
                        ? 'No discovered nodes match "$q".'
                        : 'Scanning BLE GATT, DNS-SD, mDNS & Hotspot UDP...',
                  ),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverList.builder(
              itemCount: discovered.length,
              itemBuilder: (context, index) {
                final d = discovered[index];
                final isVerified = controller.isVerifiedPeer(d.username);
                return Card(
                  child: ListTile(
                    onTap: () => engine.connectToDiscoveredPeer(
                      d.preferredAddress,
                      port: d.tcpPort,
                      username: d.username,
                      force: true,
                    ),
                    leading: UserAvatar(
                      displayName: d.displayName,
                      avatarBase64: d.avatarBase64,
                      isOnline: true,
                      showStatusDot: true,
                    ),
                    title: PeerIdentityTitle(
                      displayName: d.displayName,
                      shortTag: d.shortTag,
                      isVerified: isVerified,
                      compactBadge: true,
                    ),
                    subtitle: Text(
                      '@${d.username} • ${d.transportBadge} • ${d.detailSubtitle}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FilledButton.tonal(
                          onPressed: () => engine.connectToDiscoveredPeer(
                            d.preferredAddress,
                            port: d.tcpPort,
                            username: d.username,
                            force: true,
                          ),
                          child: const Text('Connect'),
                        ),
                        PopupMenuButton<String>(
                          tooltip: 'Node Options',
                          onSelected: (val) async {
                            if (val == 'block') {
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text('Block & Ignore Node?'),
                                  content: Text(
                                    'Silently drop all packets and beacons from ${d.displayName} (@${d.username})?',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.of(ctx).pop(false),
                                      child: const Text('Cancel'),
                                    ),
                                    FilledButton(
                                      style: FilledButton.styleFrom(
                                        backgroundColor:
                                            Theme.of(ctx).colorScheme.error,
                                        foregroundColor:
                                            Theme.of(ctx).colorScheme.onError,
                                      ),
                                      onPressed: () =>
                                          Navigator.of(ctx).pop(true),
                                      child: const Text('Block Node'),
                                    ),
                                  ],
                                ),
                              );
                              if (ok == true) {
                                await controller.blockUser(
                                  d.username,
                                  displayName: d.displayName,
                                );
                              }
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'block',
                              child: ListTile(
                                dense: true,
                                leading: Icon(Icons.block, color: Colors.red),
                                title: Text(
                                  'Block / Ignore Node',
                                  style: TextStyle(color: Colors.red),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          sliver: SliverToBoxAdapter(
            child: Text(
              'Meshtastic Multi-Hop Routing Table (${routes.length})',
              style: theme.textTheme.titleSmall,
            ),
          ),
        ),
        if (routes.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: Card(
                child: ListTile(
                  leading: const Icon(Icons.route),
                  title: Text(
                    q.isNotEmpty
                        ? 'No mesh routes match "$q".'
                        : 'No active mesh routes yet',
                  ),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverList.builder(
              itemCount: routes.length,
              itemBuilder: (context, index) {
                final r = routes[index];
                final isVerified = controller.isVerifiedPeer(r.peerId);
                return Card(
                  child: ListTile(
                    leading: UserAvatar(
                      displayName: r.displayName,
                      avatarBase64: r.avatarBase64,
                      isOnline: true,
                    ),
                    title: PeerIdentityTitle(
                      displayName: r.displayName,
                      shortTag: r.shortTag,
                      isVerified: isVerified,
                      compactBadge: true,
                    ),
                    subtitle: Text(
                      r.isDirect
                          ? '@${r.peerId} • Direct ${r.isWifiTransport ? "Wi-Fi" : "BLE"} • 1 hop (${r.rssiDbm} dBm)'
                          : '@${r.peerId} • ${r.isWifiTransport ? "Wi-Fi" : "BLE"} Relay via ${engine.routeViaSummaryForPeer(r.peerId) ?? r.viaNodeName ?? "node"} • ${r.hopCount} hops (${r.rssiDbm} dBm)',
                    ),
                  ),
                );
              },
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          sliver: SliverToBoxAdapter(
            child: Text(
              'Live Mesh Telemetry Feed',
              style: theme.textTheme.titleSmall,
            ),
          ),
        ),
        if (events.isEmpty)
          const SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
            sliver: SliverToBoxAdapter(
              child: Card(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('No events recorded yet.'),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            sliver: SliverList.builder(
              itemCount: events.length,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 8),
                child: Text(
                  events[index],
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
