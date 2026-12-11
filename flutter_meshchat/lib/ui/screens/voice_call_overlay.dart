import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../models/mesh_models.dart';
import '../../state/app_controller.dart';
import '../widgets/user_avatar.dart';

class VoiceCallOverlay extends StatelessWidget {
  final AppController controller;
  const VoiceCallOverlay({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final call = controller.voiceCallEngine.state;
    if (call.phase == VoiceCallPhase.idle) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final mins = (call.durationSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (call.durationSeconds % 60).toString().padLeft(2, '0');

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
                      ? '$mins:$secs • UDP Audio (${call.packetsSent} tx / ${call.packetsReceived} rx)'
                      : call.statusNote,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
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
