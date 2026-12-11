import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../models/mesh_models.dart';
import '../../state/app_controller.dart';
import '../widgets/user_avatar.dart';
import 'chat_screen.dart';
import 'mesh_monitor_screen.dart';
import 'settings_screen.dart';
import 'voice_call_overlay.dart';

class HomeShell extends StatefulWidget {
  final AppController controller;
  const HomeShell({super.key, required this.controller});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.controller.ensureZeroFrictionStart();
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final selectedPeer = ctrl.selectedPeer;
    final selectedGroup = ctrl.selectedGroup;

    return Stack(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 760;

            if (!isWide && (selectedPeer != null || selectedGroup != null)) {
              return PopScope(
                canPop: false,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop) ctrl.closeChat();
                },
                child: Scaffold(
                  body: SafeArea(
                    child: ChatScreen(
                      controller: ctrl,
                      peer: selectedPeer,
                      group: selectedGroup,
                      onBack: ctrl.closeChat,
                    ),
                  ),
                ),
              );
            }

            final mainBody =
                _buildTabContent(ctrl, isWide, selectedPeer, selectedGroup);

            if (isWide) {
              return Scaffold(
                body: Row(
                  children: [
                    NavigationRail(
                      selectedIndex: _tabIndex,
                      onDestinationSelected: (i) =>
                          setState(() => _tabIndex = i),
                      labelType: NavigationRailLabelType.all,
                      leading: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: UserAvatar(
                          displayName: ctrl.account?.displayName ?? 'M',
                          avatarBase64: ctrl.account?.avatarBase64 ?? '',
                          radius: 20,
                        ),
                      ),
                      destinations: const [
                        NavigationRailDestination(
                          icon: Icon(Icons.chat_bubble_outline),
                          selectedIcon: Icon(Icons.chat_bubble),
                          label: Text('Chats'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.hub_outlined),
                          selectedIcon: Icon(Icons.hub),
                          label: Text('Mesh'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.settings_outlined),
                          selectedIcon: Icon(Icons.settings),
                          label: Text('Settings'),
                        ),
                      ],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: mainBody),
                  ],
                ),
              );
            }

            return Scaffold(
              appBar: AppBar(
                title: Text(
                  _tabIndex == 0
                      ? 'MeshChat • @${ctrl.account?.username ?? ""}'
                      : _tabIndex == 1
                          ? 'Wi-Fi Mesh Network'
                          : 'Settings',
                ),
                actions: [
                  IconButton(
                    tooltip: 'Scan Wi-Fi Direct & mDNS',
                    icon: const Icon(Icons.radar),
                    onPressed: ctrl.scanMeshNow,
                  ),
                ],
              ),
              body: mainBody,
              bottomNavigationBar: NavigationBar(
                selectedIndex: _tabIndex,
                onDestinationSelected: (i) => setState(() => _tabIndex = i),
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.chat_bubble_outline),
                    selectedIcon: Icon(Icons.chat_bubble),
                    label: 'Chats',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.hub_outlined),
                    selectedIcon: Icon(Icons.hub),
                    label: 'Mesh',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: 'Settings',
                  ),
                ],
              ),
            );
          },
        ),
        VoiceCallOverlay(controller: ctrl),
      ],
    );
  }

  Widget _buildTabContent(
    AppController ctrl,
    bool isWide,
    PeerContact? selectedPeer,
    MeshGroup? selectedGroup,
  ) {
    if (_tabIndex == 1) {
      return MeshMonitorScreen(controller: ctrl);
    }
    if (_tabIndex == 2) {
      return SettingsScreen(controller: ctrl);
    }

    final listPane = _ChatsAndFriendsPane(controller: ctrl);
    if (!isWide) return listPane;

    return Row(
      children: [
        SizedBox(width: 340, child: listPane),
        const VerticalDivider(width: 1),
        Expanded(
          child: (selectedPeer == null && selectedGroup == null)
              ? const Center(
                  child: Text(
                    'Select a Friend, Group, or Nearby Wi-Fi Node to start an offline encrypted chat',
                  ),
                )
              : ChatScreen(
                  controller: ctrl,
                  peer: selectedPeer,
                  group: selectedGroup,
                ),
        ),
      ],
    );
  }
}

class _ChatsAndFriendsPane extends StatelessWidget {
  final AppController controller;
  const _ChatsAndFriendsPane({required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final friends = controller.friends;
    final groups = controller.groups;
    final discovered = controller.meshEngine.discoveredPeers;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (!controller.hasPermissions)
          Card(
            color: theme.colorScheme.errorContainer,
            child: ListTile(
              leading: const Icon(Icons.wifi_lock),
              title: const Text('Wi-Fi Discovery Permission Needed'),
              subtitle: const Text(
                'Required on Android 8-15 for Wi-Fi Direct DNS-SD & mDNS discovery.',
              ),
              trailing: FilledButton(
                onPressed: controller.requestPermissions,
                child: const Text('Grant'),
              ),
            ),
          ),
        if (discovered.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Text(
              'Nearby Active Wi-Fi & BLE Nodes',
              style: theme.textTheme.labelLarge,
            ),
          ),
          ...discovered.map(
            (d) => Card(
              child: ListTile(
                onTap: () => _connectAndOpenDiscovered(d),
                leading: UserAvatar(
                  displayName: d.displayName,
                  avatarBase64: d.avatarBase64,
                  isOnline: true,
                  showStatusDot: true,
                ),
                title: Text('${d.displayName} (@${d.username})'),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _TransportBadge(
                        label: d.transportBadge,
                        hasWifi: d.hasWifi,
                        hasBle: d.hasBle,
                      ),
                      Text(
                        d.detailSubtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                trailing: FilledButton.tonal(
                  onPressed: () => _connectAndOpenDiscovered(d),
                  child: const Text('Chat'),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Group Chats',
                  style: theme.textTheme.labelLarge,
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: () => _showCreateGroupDialog(context),
                icon: const Icon(Icons.group_add, size: 18),
                label: const Text('Create Group'),
              ),
            ],
          ),
        ),
        if (groups.isNotEmpty) ...[
          ...groups.map((g) => _GroupTile(group: g, controller: controller)),
          const SizedBox(height: 8),
        ] else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Text(
              'Create a group to message multiple friends across Wi-Fi + BLE hops.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Text(
            'Friends & Saved Chats',
            style: theme.textTheme.labelLarge,
          ),
        ),
        if (friends.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Icon(
                    Icons.people_outline,
                    size: 40,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'No saved friends yet. Nearby Wi-Fi Direct phones and Windows/Linux PCs will appear above.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          )
        else
          ...friends.map((peer) => _FriendTile(peer: peer, controller: controller)),
      ],
    );
  }

  Future<void> _showCreateGroupDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final selfUser = controller.account?.username.toLowerCase() ?? '';
    final candidates = <String, String>{};
    for (final p in controller.friends) {
      if (p.username.toLowerCase() != selfUser) {
        candidates[p.username.toLowerCase()] = p.displayName;
      }
    }
    for (final d in controller.meshEngine.discoveredPeers) {
      final u = d.username.toLowerCase();
      if (u != selfUser && !u.startsWith('ble_')) {
        candidates.putIfAbsent(u, () => d.displayName);
      }
    }
    final selected = <String>{};

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final canCreate = nameCtrl.text.trim().isNotEmpty;
          return AlertDialog(
            title: const Text('Create Offline Group'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Group Name',
                      hintText: 'e.g. Camp Mesh, Field Team',
                      prefixIcon: Icon(Icons.groups_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Select Friends to Add',
                    style: Theme.of(ctx).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  if (candidates.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'No friends discovered yet — you can still create the group and add friends later.',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: ListView(
                        shrinkWrap: true,
                        children: candidates.entries.map((e) {
                          final checked = selected.contains(e.key);
                          return CheckboxListTile(
                            dense: true,
                            value: checked,
                            title: Text(e.value),
                            subtitle: Text('@${e.key}'),
                            onChanged: (val) {
                              setDialogState(() {
                                if (val == true) {
                                  selected.add(e.key);
                                } else {
                                  selected.remove(e.key);
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                onPressed: canCreate
                    ? () async {
                        final groupName = nameCtrl.text.trim();
                        Navigator.of(ctx).pop();
                        await controller.createGroup(
                          groupName: groupName,
                          memberUsernames: selected.toList(),
                        );
                      }
                    : null,
                icon: const Icon(Icons.check),
                label: const Text('Create'),
              ),
            ],
          );
        },
      ),
    );
    nameCtrl.dispose();
  }

  Future<void> _connectAndOpenDiscovered(DiscoveredServicePeer d) async {
    await controller.meshEngine.connectToDiscoveredPeer(
      d.preferredAddress,
      port: d.tcpPort,
      username: d.username,
      force: true,
    );
    await controller.addFriendAndOpen(
      PeerContact(
        ownerUsername: controller.account!.username,
        username: d.username,
        displayName: d.displayName,
        publicKeyBase64: d.publicKeyBase64,
        avatarBase64: d.avatarBase64,
        isFriend: true,
        reachability: PeerReachability.directWifi,
        hopCount: 1,
        wifiIp: d.wifiAddress,
        bleDeviceId: d.bleDeviceId,
        lastIpAddress: d.wifiAddress,
        deviceAddress: d.p2pAddress ??
            (d.bleDeviceId != null ? 'ble:${d.bleDeviceId}' : null),
        lastSeenMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }
}

class _TransportBadge extends StatelessWidget {
  final String label;
  final bool hasWifi;
  final bool hasBle;

  const _TransportBadge({
    required this.label,
    required this.hasWifi,
    required this.hasBle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: hasWifi
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasWifi) const Icon(Icons.wifi, size: 12),
          if (hasWifi && hasBle) const SizedBox(width: 3),
          if (hasBle) const Icon(Icons.bluetooth, size: 12),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupTile extends StatelessWidget {
  final MeshGroup group;
  final AppController controller;

  const _GroupTile({required this.group, required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = controller.selectedGroupId == group.groupId;

    return Card(
      color: selected ? theme.colorScheme.secondaryContainer : null,
      child: ListTile(
        onTap: () => controller.openGroupChat(group.groupId),
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.primaryContainer,
          foregroundColor: theme.colorScheme.onPrimaryContainer,
          child: const Icon(Icons.groups),
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                group.groupName,
                style: const TextStyle(fontWeight: FontWeight.w600),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '${group.members.length} members',
                style: theme.textTheme.labelSmall?.copyWith(fontSize: 10),
              ),
            ),
          ],
        ),
        subtitle: Text(
          group.lastMessagePreview.isNotEmpty
              ? group.lastMessagePreview
              : '@${group.members.join(", @")}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: group.unreadCount > 0
            ? Badge(label: Text('${group.unreadCount}'))
            : null,
      ),
    );
  }
}

class _FriendTile extends StatelessWidget {
  final PeerContact peer;
  final AppController controller;

  const _FriendTile({required this.peer, required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = controller.selectedPeerUsername == peer.username;
    final isRelay = peer.reachability == PeerReachability.meshRelay;
    final statusLabel = !peer.isActiveOnline
        ? 'Offline'
        : isRelay
            ? '${peer.hopCount} hops'
            : 'Online';

    return Card(
      color: selected ? theme.colorScheme.secondaryContainer : null,
      child: ListTile(
        onTap: () => controller.openChat(peer.username),
        leading: UserAvatar(
          displayName: peer.displayName,
          avatarBase64: peer.avatarBase64,
          isOnline: peer.isActiveOnline,
          showStatusDot: true,
          onlineDotColor: AppTheme.meshAccentMint,
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                peer.displayName,
                style: const TextStyle(fontWeight: FontWeight.w600),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: peer.isActiveOnline
                    ? AppTheme.meshAccentMint.withValues(alpha: 0.16)
                    : theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.circle,
                    size: 7,
                    color: peer.isActiveOnline
                        ? AppTheme.meshAccentMint
                        : Colors.grey,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    statusLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      color: peer.isActiveOnline
                          ? AppTheme.meshAccentMint
                          : theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        subtitle: Text(
          peer.lastMessagePreview.isNotEmpty
              ? (isRelay && peer.viaPeerName != null && peer.viaPeerName!.isNotEmpty
                  ? '${peer.lastMessagePreview} • via ${peer.viaPeerName}'
                  : peer.lastMessagePreview)
              : (isRelay
                  ? '@${peer.username} • ${peer.hopCount} hops${peer.viaPeerName != null && peer.viaPeerName!.isNotEmpty ? " • via ${peer.viaPeerName}" : ""}'
                  : peer.isActiveOnline
                      ? '@${peer.username} • Online (Wi-Fi)'
                      : '@${peer.username} • Offline (Queued on send)'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: peer.unreadCount > 0
            ? Badge(label: Text('${peer.unreadCount}'))
            : null,
      ),
    );
  }
}
