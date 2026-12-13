import 'package:flutter/material.dart';
import '../../state/app_controller.dart';
import '../widgets/user_avatar.dart';
import 'qr_friend_screen.dart';

class MeshMonitorScreen extends StatelessWidget {
  final AppController controller;
  const MeshMonitorScreen({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final engine = controller.meshEngine;
    final discovered = engine.discoveredPeers;
    final routes = engine.activeRoutes;

    return ListView(
      padding: const EdgeInsets.all(16),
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
                    Switch(
                      value: controller.settings.meshEnabled,
                      onChanged: (v) => controller.updateSettings(
                        controller.settings.copyWith(meshEnabled: v),
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.tonalIcon(
                      onPressed: controller.scanMeshNow,
                      icon: const Icon(Icons.radar),
                      label: const Text('Scan'),
                    ),
                    const SizedBox(width: 6),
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
                Text(
                  'Local IP: ${engine.localIp ?? "Not assigned"}  •  '
                  'Routes: ${routes.length}  •  '
                  'Packets Relayed: ${engine.packetsRelayed}\n'
                  'BLE PHY: ${engine.blePhyLabel}'
                  '${engine.wifiAwareActive ? "  •  Wi-Fi Aware NAN Active" : ""}'
                  '${engine.isWifiGroupOwner ? "  •  Wi-Fi Direct Group Owner" : ""}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text('Discovered Nodes (Unified Wi-Fi & BLE)', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        if (discovered.isEmpty)
          const Card(
            child: ListTile(
              leading: Icon(Icons.wifi_find),
              title: Text('Scanning BLE GATT, DNS-SD, mDNS & Hotspot UDP...'),
            ),
          )
        else
          ...discovered.map(
            (d) => Card(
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
                title: Text('${d.displayName} (@${d.username})'),
                subtitle: Text('${d.transportBadge} • ${d.detailSubtitle}'),
                trailing: FilledButton.tonal(
                  onPressed: () => engine.connectToDiscoveredPeer(
                    d.preferredAddress,
                    port: d.tcpPort,
                    username: d.username,
                    force: true,
                  ),
                  child: const Text('Connect'),
                ),
              ),
            ),
          ),
        const SizedBox(height: 14),
        Text('Meshtastic Multi-Hop Routing Table', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        if (routes.isEmpty)
          const Card(
            child: ListTile(
              leading: Icon(Icons.route),
              title: Text('No active mesh routes yet'),
            ),
          )
        else
          ...routes.map(
            (r) => Card(
              child: ListTile(
                leading: UserAvatar(
                  displayName: r.displayName,
                  avatarBase64: r.avatarBase64,
                  isOnline: true,
                ),
                title: Text('${r.displayName} (@${r.peerId})'),
                subtitle: Text(
                  r.isDirect
                      ? 'Direct Link • 1 hop'
                      : 'Mesh Relay via ${r.viaNodeName ?? "node"} • ${r.hopCount} hops',
                ),
              ),
            ),
          ),
        const SizedBox(height: 14),
        Text('Live Mesh Telemetry Feed', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: engine.recentEvents.isEmpty
                ? const Text('No events recorded yet.')
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: engine.recentEvents
                        .take(25)
                        .map(
                          (e) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              e,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
          ),
        ),
      ],
    );
  }
}
