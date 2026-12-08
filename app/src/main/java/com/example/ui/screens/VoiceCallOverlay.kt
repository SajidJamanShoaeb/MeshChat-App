package com.example.ui.screens

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Call
import androidx.compose.material.icons.filled.CallEnd
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MicOff
import androidx.compose.material.icons.filled.VolumeUp
import androidx.compose.material.icons.outlined.VolumeUp
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.example.network.VoiceCallPhase
import com.example.network.VoiceCallUiState
import com.example.ui.theme.StatusDirectOnline

@Composable
fun VoiceCallOverlay(
    callState: VoiceCallUiState,
    onAccept: () -> Unit,
    onDecline: () -> Unit,
    onEnd: () -> Unit,
    onToggleMute: () -> Unit,
    onToggleSpeaker: () -> Unit
) {
    if (callState.phase == VoiceCallPhase.IDLE) return

    val pulseTransition = rememberInfiniteTransition(label = "call_pulse")
    val pulseScale by pulseTransition.animateFloat(
        initialValue = 0.96f,
        targetValue = 1.08f,
        animationSpec = infiniteRepeatable(
            animation = tween(900),
            repeatMode = RepeatMode.Reverse
        ),
        label = "scale"
    )

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    colors = listOf(Color(0xFF071915), Color(0xFF0B2B25), Color(0xFF05110E))
                )
            )
            .statusBarsPadding()
            .navigationBarsPadding()
            .padding(24.dp)
            .testTag("voice_call_overlay")
    ) {
        Column(
            modifier = Modifier.fillMaxSize(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Surface(
                    color = Color(0x2234D399),
                    shape = RoundedCornerShape(50.dp)
                ) {
                    Text(
                        text = "OFFLINE WI-FI UDP VOICE",
                        style = MaterialTheme.typography.labelSmall,
                        color = Color(0xFF6EE7B7),
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp)
                    )
                }
                Spacer(modifier = Modifier.height(10.dp))
                Text(
                    text = when (callState.phase) {
                        VoiceCallPhase.OUTGOING_RINGING -> "Calling over Wi-Fi…"
                        VoiceCallPhase.INCOMING_RINGING -> "Incoming Wi-Fi Call"
                        VoiceCallPhase.ACTIVE -> formatCallDuration(callState.durationSeconds)
                        VoiceCallPhase.IDLE -> ""
                    },
                    style = MaterialTheme.typography.titleMedium,
                    color = Color(0xFFA7F3D0)
                )
            }

            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Box(
                    modifier = Modifier
                        .size(132.dp)
                        .scale(if (callState.phase != VoiceCallPhase.ACTIVE) pulseScale else 1f)
                        .clip(CircleShape)
                        .background(Color(0xFF0F766E)),
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        text = (callState.peerDisplayName.ifBlank { callState.peerUsername })
                            .take(2).uppercase(),
                        style = MaterialTheme.typography.displaySmall,
                        color = Color.White,
                        fontWeight = FontWeight.Bold
                    )
                }
                Spacer(modifier = Modifier.height(18.dp))
                Text(
                    text = callState.peerDisplayName.ifBlank { callState.peerUsername },
                    style = MaterialTheme.typography.headlineMedium,
                    color = Color.White
                )
                Text(
                    text = "@${callState.peerUsername}",
                    style = MaterialTheme.typography.labelMedium,
                    color = Color(0xFF6EE7B7)
                )
                if (callState.phase == VoiceCallPhase.ACTIVE) {
                    Spacer(modifier = Modifier.height(10.dp))
                    Text(
                        text = "UDP TX ${callState.packetsSent} • RX ${callState.packetsReceived}",
                        style = MaterialTheme.typography.labelSmall,
                        color = Color(0xFF94A3B8)
                    )
                }
            }

            if (callState.phase == VoiceCallPhase.INCOMING_RINGING) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceEvenly
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        FilledIconButton(
                            onClick = onDecline,
                            colors = IconButtonDefaults.filledIconButtonColors(
                                containerColor = Color(0xFFDC2626),
                                contentColor = Color.White
                            ),
                            modifier = Modifier
                                .size(68.dp)
                                .testTag("call_decline_button")
                        ) {
                            Icon(Icons.Default.CallEnd, contentDescription = "Decline call")
                        }
                        Spacer(modifier = Modifier.height(8.dp))
                        Text("Decline", color = Color.White, style = MaterialTheme.typography.labelMedium)
                    }

                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        FilledIconButton(
                            onClick = onAccept,
                            colors = IconButtonDefaults.filledIconButtonColors(
                                containerColor = StatusDirectOnline,
                                contentColor = Color.White
                            ),
                            modifier = Modifier
                                .size(68.dp)
                                .testTag("call_accept_button")
                        ) {
                            Icon(Icons.Default.Call, contentDescription = "Accept call")
                        }
                        Spacer(modifier = Modifier.height(8.dp))
                        Text("Accept", color = Color.White, style = MaterialTheme.typography.labelMedium)
                    }
                }
            } else {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceEvenly,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        FilledIconButton(
                            onClick = onToggleMute,
                            colors = IconButtonDefaults.filledIconButtonColors(
                                containerColor = if (callState.isMuted) Color.White else Color(0x33FFFFFF),
                                contentColor = if (callState.isMuted) Color(0xFF071915) else Color.White
                            ),
                            modifier = Modifier
                                .size(58.dp)
                                .testTag("call_mute_button")
                        ) {
                            Icon(
                                imageVector = if (callState.isMuted) Icons.Default.MicOff else Icons.Default.Mic,
                                contentDescription = if (callState.isMuted) "Unmute" else "Mute"
                            )
                        }
                        Spacer(modifier = Modifier.height(6.dp))
                        Text(
                            text = if (callState.isMuted) "Muted" else "Mute",
                            color = Color.White,
                            style = MaterialTheme.typography.labelSmall
                        )
                    }

                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        FilledIconButton(
                            onClick = onEnd,
                            colors = IconButtonDefaults.filledIconButtonColors(
                                containerColor = Color(0xFFDC2626),
                                contentColor = Color.White
                            ),
                            modifier = Modifier
                                .size(68.dp)
                                .testTag("call_end_button")
                        ) {
                            Icon(Icons.Default.CallEnd, contentDescription = "End call")
                        }
                        Spacer(modifier = Modifier.height(6.dp))
                        Text("End", color = Color.White, style = MaterialTheme.typography.labelSmall)
                    }

                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        FilledIconButton(
                            onClick = onToggleSpeaker,
                            colors = IconButtonDefaults.filledIconButtonColors(
                                containerColor = if (callState.isSpeakerOn) Color.White else Color(0x33FFFFFF),
                                contentColor = if (callState.isSpeakerOn) Color(0xFF071915) else Color.White
                            ),
                            modifier = Modifier
                                .size(58.dp)
                                .testTag("call_speaker_button")
                        ) {
                            Icon(
                                imageVector = if (callState.isSpeakerOn) {
                                    Icons.Default.VolumeUp
                                } else {
                                    Icons.Outlined.VolumeUp
                                },
                                contentDescription = "Toggle speakerphone"
                            )
                        }
                        Spacer(modifier = Modifier.height(6.dp))
                        Text(
                            text = "Speaker",
                            color = Color.White,
                            style = MaterialTheme.typography.labelSmall
                        )
                    }
                }
            }
        }
    }
}

private fun formatCallDuration(seconds: Long): String {
    val m = seconds / 60
    val s = seconds % 60
    return "%02d:%02d".format(m, s)
}
