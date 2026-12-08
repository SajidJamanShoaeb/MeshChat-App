package com.example.ui.screens

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BatteryChargingFull
import androidx.compose.material.icons.filled.BatteryStd
import androidx.compose.material.icons.filled.Hub
import androidx.compose.material.icons.filled.Radar
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.example.R
import com.example.data.preferences.UserMeshSettings
import com.example.network.BatteryTelemetryState
import com.example.network.MeshNetworkUiState
import com.example.network.MeshRouteEntry
import com.example.ui.theme.StatusDirectOnline
import com.example.ui.theme.StatusMeshReachable
import kotlin.math.cos
import kotlin.math.sin

@Composable
fun MeshMonitorScreen(
    localUsername: String,
    meshState: MeshNetworkUiState,
    batteryTelemetry: BatteryTelemetryState,
    settings: UserMeshSettings,
    modifier: Modifier = Modifier
) {
    Box(
        modifier = modifier.fillMaxSize(),
        contentAlignment = Alignment.TopCenter
    ) {
        Column(
            modifier = Modifier
                .widthIn(max = 720.dp)
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Text(
                text = stringResource(R.string.mesh_monitor_title),
                style = MaterialTheme.typography.headlineSmall
            )

            Card(
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                shape = RoundedCornerShape(20.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("mesh_topology_card")
            ) {
                Column(modifier = Modifier.padding(16.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(
                                imageVector = Icons.Default.Radar,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.primary
                            )
                            Spacer(modifier = Modifier.width(8.dp))
                            Text(
                                text = "Wi-Fi Mesh (@$localUsername)",
                                style = MaterialTheme.typography.titleMedium
                            )
                        }
                        Surface(
                            color = if (settings.meshExtenderEnabled) {
                                StatusDirectOnline.copy(alpha = 0.14f)
                            } else {
                                MaterialTheme.colorScheme.surfaceVariant
                            },
                            shape = RoundedCornerShape(8.dp)
                        ) {
                            Text(
                                text = if (settings.meshExtenderEnabled) {
                                    "EXTENDER ${settings.hopLimit}H"
                                } else {
                                    "DIRECT ONLY"
                                },
                                style = MaterialTheme.typography.labelSmall,
                                color = if (settings.meshExtenderEnabled) {
                                    StatusDirectOnline
                                } else {
                                    MaterialTheme.colorScheme.onSurfaceVariant
                                },
                                modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp)
                            )
                        }
                    }

                    Spacer(modifier = Modifier.height(6.dp))
                    Text(
                        text = buildString {
                            append("IP: ${meshState.localIpAddress ?: "Pending"}")
                            append(" • mDNS: ${if (meshState.isMdnsActive) "ON" else "OFF"}")
                            append(" • P2P: ${if (meshState.isGroupOwner) "Group Owner" else "Client"}")
                            append(" • Discovered: ${meshState.discoveredPreConnectPeers.size}")
                        },
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )

                    Spacer(modifier = Modifier.height(12.dp))

                    MeshTopologyCanvas(
                        routes = meshState.activeRoutes,
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(210.dp)
                    )

                    Spacer(modifier = Modifier.height(12.dp))

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        StatMiniTile(
                            label = "Direct Wi-Fi",
                            value = meshState.directPeersCount.toString(),
                            accent = StatusDirectOnline,
                            modifier = Modifier.weight(1f)
                        )
                        StatMiniTile(
                            label = "Mesh Hops",
                            value = meshState.meshOnlyPeersCount.toString(),
                            accent = StatusMeshReachable,
                            modifier = Modifier.weight(1f)
                        )
                        StatMiniTile(
                            label = "Relayed",
                            value = meshState.packetsRelayedCount.toString(),
                            accent = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.weight(1f)
                        )
                    }
                }
            }

            Card(
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                shape = RoundedCornerShape(20.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(
                    modifier = Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(
                            imageVector = if (batteryTelemetry.isCharging) {
                                Icons.Default.BatteryChargingFull
                            } else {
                                Icons.Default.BatteryStd
                            },
                            contentDescription = null,
                            tint = if (batteryTelemetry.isRelayAllowedByBattery) {
                                StatusDirectOnline
                            } else {
                                StatusMeshReachable
                            }
                        )
                        Spacer(modifier = Modifier.width(8.dp))
                        Text(
                            text = "Wi-Fi Duty-Cycle & Background Status",
                            style = MaterialTheme.typography.titleMedium
                        )
                    }

                    Text(
                        text = "Battery: ${batteryTelemetry.batteryPercent}% " +
                            (if (batteryTelemetry.isCharging) "(Charging)" else "(Discharging)") +
                            " • Background Service: ${if (settings.backgroundRunningEnabled) "ON" else "OFF"}",
                        style = MaterialTheme.typography.bodyMedium
                    )
                    Text(
                        text = "Profile: ${settings.powerProfile.title} • Auto-pause < ${settings.autoPauseBelowBatteryPercent}%",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    if (batteryTelemetry.throttleReason != null) {
                        Surface(
                            color = StatusMeshReachable.copy(alpha = 0.16f),
                            shape = RoundedCornerShape(10.dp),
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text(
                                text = batteryTelemetry.throttleReason,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurface,
                                modifier = Modifier.padding(10.dp)
                            )
                        }
                    }
                }
            }

            Card(
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                shape = RoundedCornerShape(20.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(
                    modifier = Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(
                            imageVector = Icons.Default.Hub,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary
                        )
                        Spacer(modifier = Modifier.width(8.dp))
                        Text(
                            text = "Meshtastic Packet & Relay Log",
                            style = MaterialTheme.typography.titleMedium
                        )
                    }
                    if (meshState.recentEvents.isEmpty()) {
                        Text(
                            text = "No Wi-Fi Direct or relay events recorded yet.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    } else {
                        meshState.recentEvents.forEach { event ->
                            Text(
                                text = "• $event",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun MeshTopologyCanvas(
    routes: List<MeshRouteEntry>,
    modifier: Modifier = Modifier
) {
    val primary = MaterialTheme.colorScheme.primary
    val outline = MaterialTheme.colorScheme.outlineVariant

    Box(
        modifier = modifier
            .background(
                MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.45f),
                RoundedCornerShape(16.dp)
            )
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val center = Offset(size.width / 2f, size.height / 2f)
            val innerRing = size.minDimension * 0.27f
            val outerRing = size.minDimension * 0.42f

            drawCircle(color = outline, radius = innerRing, center = center, style = Stroke(width = 2f))
            drawCircle(
                color = outline.copy(alpha = 0.6f),
                radius = outerRing,
                center = center,
                style = Stroke(width = 2f, pathEffect = PathEffect.dashPathEffect(floatArrayOf(10f, 10f)))
            )

            drawCircle(color = primary, radius = 16f, center = center)

            val direct = routes.filter { it.isDirect }
            val multiHop = routes.filter { !it.isDirect }

            val directPositions = mutableMapOf<String, Offset>()
            direct.forEachIndexed { index, peer ->
                val angle = (2.0 * Math.PI * index / direct.size.coerceAtLeast(1)) - Math.PI / 2.0
                val pos = Offset(
                    x = center.x + (innerRing * cos(angle)).toFloat(),
                    y = center.y + (innerRing * sin(angle)).toFloat()
                )
                directPositions[peer.displayName] = pos
                drawLine(color = StatusDirectOnline, start = center, end = pos, strokeWidth = 4f)
                drawCircle(color = StatusDirectOnline, radius = 12f, center = pos)
            }

            multiHop.forEachIndexed { index, peer ->
                val angle = (2.0 * Math.PI * index / multiHop.size.coerceAtLeast(1)) + 0.4
                val pos = Offset(
                    x = center.x + (outerRing * cos(angle)).toFloat(),
                    y = center.y + (outerRing * sin(angle)).toFloat()
                )
                val relayAnchor = peer.viaNodeName?.let { directPositions[it] } ?: center
                drawLine(
                    color = StatusMeshReachable,
                    start = relayAnchor,
                    end = pos,
                    strokeWidth = 3f,
                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(8f, 6f))
                )
                drawCircle(color = StatusMeshReachable, radius = 11f, center = pos)
            }
        }

        if (routes.isEmpty()) {
            Text(
                text = "Wi-Fi Direct Node Ready • Scanning DNS-SD",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 10.dp)
            )
        }
    }
}

@Composable
private fun StatMiniTile(
    label: String,
    value: String,
    accent: Color,
    modifier: Modifier = Modifier
) {
    Surface(
        color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.6f),
        shape = RoundedCornerShape(14.dp),
        modifier = modifier
    ) {
        Column(
            modifier = Modifier.padding(12.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Text(
                text = value,
                style = MaterialTheme.typography.titleLarge,
                color = accent,
                fontWeight = FontWeight.Bold
            )
            Text(
                text = label,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}
