import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../models/mesh_models.dart';
import '../../state/app_controller.dart';
import '../widgets/user_avatar.dart';

class VoiceCallOverlay extends StatefulWidget {
  final AppController controller;
  const VoiceCallOverlay({super.key, required this.controller});

  @override
  State<VoiceCallOverlay> createState() => _VoiceCallOverlayState();
}

class _VoiceCallOverlayState extends State<VoiceCallOverlay> {
  bool _expandedIncoming = false;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final call = controller.voiceCallEngine.state;
    if (call.phase == VoiceCallPhase.idle) {
      if (_expandedIncoming) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _expandedIncoming = false);
        });
      }
      return const SizedBox.shrink();
    }

    if (call.phase == VoiceCallPhase.incomingRinging && !_expandedIncoming) {
      return _IncomingCallBannerOverlay(
        call: call,
        onExpand: () => setState(() => _expandedIncoming = true),
        onDecline: () => controller.meshEngine.declineOrEndCall(),
        onAccept: () => controller.meshEngine.acceptIncomingCall(),
      );
    }

    if (call.isVideoCall) {
      return _VideoCallView(controller: controller, call: call);
    }

    final theme = Theme.of(context);
    final mins = (call.durationSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (call.durationSeconds % 60).toString().padLeft(2, '0');
    final isBleActive =
        call.isBleFallback && (call.peerIp == null || call.peerIp!.isEmpty);
    final relayBanner = isBleActive
        ? 'BLE Audio Fallback (${call.packetsSent} tx / ${call.packetsReceived} rx)'
        : (call.isMultiHopRelay || call.hopCount > 1)
            ? 'Connected (Mesh Relay • ${call.hopCount} Hops)'
            : 'UDP:45460 (${call.packetsSent} tx / ${call.packetsReceived} rx)';

    return Material(
      color: theme.colorScheme.surface.withValues(alpha: 0.97),
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                UserAvatar(
                  displayName: call.peerDisplayName,
                  avatarBase64: call.peerAvatarBase64,
                  radius: 46,
                  isOnline: call.phase == VoiceCallPhase.active,
                  onlineDotColor: AppTheme.meshAccentMint,
                ),
                const SizedBox(height: 18),
                Text(
                  call.peerDisplayName,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  call.phase == VoiceCallPhase.active
                      ? '$mins:$secs • $relayBanner'
                      : call.statusNote,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (call.phase == VoiceCallPhase.active) ...[
                  const SizedBox(height: 4),
                  Text(
                    'UDP:45460 • Q: ${call.queueDepth}/${call.queueCapacity} • Dropped: ${call.droppedPackets}',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant
                          .withValues(alpha: 0.85),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (call.isGroupCall) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Group call limited to ${call.maxGroupCallHops} hops',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant
                            .withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ],
                if (call.isPausedForGsmCall) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.amber.shade700),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.phone_in_talk,
                          size: 16,
                          color: Colors.amber.shade800,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Paused for GSM Phone Call',
                          style: TextStyle(
                            color: Colors.amber.shade900,
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 44),
                if (call.phase == VoiceCallPhase.incomingRinging)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      FloatingActionButton.large(
                        heroTag: 'decline_call',
                        backgroundColor: AppTheme.coralCall,
                        foregroundColor: Colors.white,
                        onPressed: () =>
                            controller.meshEngine.declineOrEndCall(),
                        child: const Icon(Icons.call_end),
                      ),
                      const SizedBox(width: 36),
                      FloatingActionButton.large(
                        heroTag: 'accept_call',
                        backgroundColor: AppTheme.meshAccentMint,
                        foregroundColor: Colors.white,
                        onPressed: () =>
                            controller.meshEngine.acceptIncomingCall(),
                        child: const Icon(Icons.call),
                      ),
                    ],
                  )
                else
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton.filledTonal(
                        iconSize: 28,
                        onPressed: controller.voiceCallEngine.toggleMute,
                        icon: Icon(call.isMuted ? Icons.mic_off : Icons.mic),
                      ),
                      const SizedBox(width: 24),
                      FloatingActionButton.large(
                        heroTag: 'end_call',
                        backgroundColor: AppTheme.coralCall,
                        foregroundColor: Colors.white,
                        onPressed: () =>
                            controller.meshEngine.declineOrEndCall(),
                        child: const Icon(Icons.call_end),
                      ),
                      const SizedBox(width: 24),
                      IconButton.filledTonal(
                        iconSize: 28,
                        onPressed: controller.voiceCallEngine.toggleSpeaker,
                        icon: Icon(
                          call.isSpeakerOn
                              ? Icons.volume_up
                              : Icons.hearing,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _IncomingCallBannerOverlay extends StatelessWidget {
  final VoiceCallState call;
  final VoidCallback onExpand;
  final VoidCallback onDecline;
  final VoidCallback onAccept;

  const _IncomingCallBannerOverlay({
    required this.call,
    required this.onExpand,
    required this.onDecline,
    required this.onAccept,
  });

  @override
  Widget build(BuildContext context) {
    final isBleIncoming =
        call.isBleFallback && (call.peerIp == null || call.peerIp!.isEmpty);
    final subtitle = isBleIncoming
        ? 'Incoming ${call.isVideoCall ? "Video" : "Voice"} Call • BLE Fallback'
        : call.isMultiHopRelay || call.hopCount > 1
            ? 'Incoming ${call.isVideoCall ? "Video" : "Voice"} Call • Mesh Relay (${call.hopCount} Hops)'
            : 'Incoming ${call.isVideoCall ? "Video" : "Voice"} Call • Offline Wi-Fi';

    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Material(
              elevation: 12,
              borderRadius: BorderRadius.circular(20),
              color: const Color(0xFF132028),
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: onExpand,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      UserAvatar(
                        displayName: call.peerDisplayName,
                        avatarBase64: call.peerAvatarBase64,
                        radius: 24,
                        isOnline: true,
                        onlineDotColor: AppTheme.meshAccentMint,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              call.peerDisplayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 15.5,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        tooltip: 'Decline Call',
                        style: IconButton.styleFrom(
                          backgroundColor: AppTheme.coralCall,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: onDecline,
                        icon: const Icon(Icons.call_end),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        tooltip: 'Answer Call',
                        style: IconButton.styleFrom(
                          backgroundColor: AppTheme.meshAccentMint,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: onAccept,
                        icon: Icon(
                          call.isVideoCall ? Icons.videocam : Icons.call,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoCallView extends StatelessWidget {
  final AppController controller;
  final VoiceCallState call;

  const _VideoCallView({required this.controller, required this.call});

  @override
  Widget build(BuildContext context) {
    final engine = controller.voiceCallEngine;
    final mins = (call.durationSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (call.durationSeconds % 60).toString().padLeft(2, '0');
    final relaySuffix = (call.isMultiHopRelay || call.hopCount > 1)
        ? ' • Mesh Relay (${call.hopCount} Hops)'
        : '';

    return Material(
      color: Colors.black,
      child: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: ValueListenableBuilder<Uint8List?>(
                valueListenable: engine.remoteVideoFrame,
                builder: (context, frame, _) {
                  if (frame != null &&
                      frame.isNotEmpty &&
                      !call.isLowBandwidthAudioOnly) {
                    return Image.memory(
                      frame,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    );
                  }
                  return Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xFF0E2924), Color(0xFF0A0F14)],
                      ),
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          UserAvatar(
                            displayName: call.peerDisplayName,
                            avatarBase64: call.peerAvatarBase64,
                            radius: 52,
                            isOnline: call.phase == VoiceCallPhase.active,
                            onlineDotColor: AppTheme.meshAccentMint,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            call.peerDisplayName,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            call.isBleFallback &&
                                    (call.peerIp == null ||
                                        call.peerIp!.isEmpty)
                                ? 'BLE Audio Fallback • Waiting for Wi-Fi IP'
                                : call.isLowBandwidthAudioOnly
                                    ? 'Audio-only fallback • Weak Wi-Fi link'
                                    : call.phase == VoiceCallPhase.active
                                        ? 'Waiting for peer camera...'
                                        : call.statusNote,
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            Positioned(
              top: 14,
              left: 16,
              right: 136,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      call.peerDisplayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      call.phase == VoiceCallPhase.active
                          ? '$mins:$secs$relaySuffix • ${call.videoFramesReceived} rx / ${call.videoFramesSent} tx'
                          : call.statusNote,
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    if (call.phase == VoiceCallPhase.active)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          'UDP:45460 • Q: ${call.queueDepth}/${call.queueCapacity} • Dropped: ${call.droppedPackets}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 10,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    if (call.isPausedForGsmCall)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          'Paused for GSM Phone Call',
                          style: TextStyle(
                            color: Colors.amberAccent,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (call.isCameraOn)
              Positioned(
                top: 14,
                right: 14,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    width: 108,
                    height: 152,
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      border: Border.all(color: Colors.white30, width: 1.5),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: ValueListenableBuilder<Uint8List?>(
                      valueListenable: engine.localVideoFrame,
                      builder: (context, localFrame, _) {
                        if (localFrame != null && localFrame.isNotEmpty) {
                          return Image.memory(
                            localFrame,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                          );
                        }
                        return const Center(
                          child: Icon(
                            Icons.videocam,
                            color: Colors.white54,
                            size: 28,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 24,
              child: call.phase == VoiceCallPhase.incomingRinging
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FloatingActionButton.large(
                          heroTag: 'decline_video_call',
                          backgroundColor: AppTheme.coralCall,
                          foregroundColor: Colors.white,
                          onPressed: () =>
                              controller.meshEngine.declineOrEndCall(),
                          child: const Icon(Icons.call_end),
                        ),
                        const SizedBox(width: 42),
                        FloatingActionButton.large(
                          heroTag: 'accept_video_call',
                          backgroundColor: AppTheme.meshAccentMint,
                          foregroundColor: Colors.white,
                          onPressed: () =>
                              controller.meshEngine.acceptIncomingCall(),
                          child: const Icon(Icons.videocam),
                        ),
                      ],
                    )
                  : Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          IconButton(
                            tooltip: call.isMuted ? 'Unmute Mic' : 'Mute Mic',
                            color: Colors.white,
                            onPressed: engine.toggleMute,
                            icon: Icon(
                              call.isMuted ? Icons.mic_off : Icons.mic,
                            ),
                          ),
                          IconButton(
                            tooltip: call.isCameraOn
                                ? 'Turn Camera Off'
                                : 'Turn Camera On',
                            color: Colors.white,
                            onPressed: engine.toggleCamera,
                            icon: Icon(
                              call.isCameraOn
                                  ? Icons.videocam
                                  : Icons.videocam_off,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Flip Camera',
                            color: Colors.white,
                            onPressed: call.isCameraOn ? engine.flipCamera : null,
                            icon: const Icon(Icons.cameraswitch_outlined),
                          ),
                          IconButton(
                            tooltip: 'Speaker',
                            color: Colors.white,
                            onPressed: engine.toggleSpeaker,
                            icon: Icon(
                              call.isSpeakerOn
                                  ? Icons.volume_up
                                  : Icons.hearing,
                            ),
                          ),
                          FloatingActionButton(
                            heroTag: 'end_video_call',
                            backgroundColor: AppTheme.coralCall,
                            foregroundColor: Colors.white,
                            onPressed: () =>
                                controller.meshEngine.declineOrEndCall(),
                            child: const Icon(Icons.call_end),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
