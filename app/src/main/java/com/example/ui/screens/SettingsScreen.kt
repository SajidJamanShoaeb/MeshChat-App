package com.example.ui.screens

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Logout
import androidx.compose.material.icons.filled.BatterySaver
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.DarkMode
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.Hub
import androidx.compose.material.icons.filled.NotificationsActive
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Security
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.example.R
import com.example.data.local.LocalAccountEntity
import com.example.data.preferences.BatteryPowerProfile
import com.example.data.preferences.UserMeshSettings
import com.example.network.BatteryTelemetryState
import com.example.permissions.PermissionHelper
import com.example.security.CryptoManager
import com.example.ui.theme.AppThemeMode
import com.example.ui.theme.StatusDirectOnline
import com.example.ui.theme.StatusMeshReachable
import kotlin.math.roundToInt

@Composable
fun SettingsScreen(
    account: LocalAccountEntity?,
    settings: UserMeshSettings,
    batteryTelemetry: BatteryTelemetryState,
    onThemeChanged: (AppThemeMode) -> Unit,
    onMeshExtenderToggled: (Boolean) -> Unit,
    onHopLimitChanged: (Int) -> Unit,
    onBackgroundRunningToggled: (Boolean) -> Unit,
    onPowerProfileSelected: (BatteryPowerProfile) -> Unit,
    onAutoPauseChanged: (Int) -> Unit,
    onUpdateDisplayName: (String, (Boolean, String) -> Unit) -> Unit,
    onRequestIgnoreBatteryOptimizations: () -> Unit,
    onRequestPermissions: () -> Unit,
    onLogout: () -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val permissionChecklist = remember(batteryTelemetry, settings) {
        PermissionHelper.inspectPermissions(context)
    }

    var showEditNameDialog by rememberSaveable { mutableStateOf(false) }
    var showLogoutDialog by rememberSaveable { mutableStateOf(false) }
    var nameFeedback by rememberSaveable { mutableStateOf<String?>(null) }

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
                text = stringResource(R.string.settings_title),
                style = MaterialTheme.typography.headlineSmall
            )

            // 1. Profile Management
            Card(
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                shape = RoundedCornerShape(20.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(
                    modifier = Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(
                                imageVector = Icons.Default.Person,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.primary
                            )
                            Spacer(modifier = Modifier.width(10.dp))
                            Column {
                                Text(
                                    text = account?.displayName ?: "Local User",
                                    style = MaterialTheme.typography.titleMedium
                                )
                                Text(
                                    text = "@${account?.username ?: "unknown"}",
                                    style = MaterialTheme.typography.labelMedium,
                                    color = MaterialTheme.colorScheme.primary
                                )
                            }
                        }
                        IconButton(
                            onClick = { showEditNameDialog = true },
                            modifier = Modifier
                                .minimumInteractiveComponentSize()
                                .testTag("edit_display_name_button")
                        ) {
                            Icon(Icons.Default.Edit, contentDescription = "Edit display name")
                        }
                    }

                    if (account != null) {
                        Surface(
                            color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.6f),
                            shape = RoundedCornerShape(10.dp),
                            modifier = Modifier.fillMaxWidth()
                        ) {
                            Text(
                                text = "ECDH Key ID: ${CryptoManager.fingerprintOf(account.publicKeyBase64)}",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(10.dp)
                            )
                        }
                    }

                    if (nameFeedback != null) {
                        Text(
                            text = nameFeedback.orEmpty(),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.primary
                        )
                    }

                    OutlinedButton(
                        onClick = { showLogoutDialog = true },
                        colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error),
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("logout_button")
                    ) {
                        Icon(
                            imageVector = Icons.AutoMirrored.Filled.Logout,
                            contentDescription = null,
                            modifier = Modifier.size(18.dp)
                        )
                        Spacer(modifier = Modifier.width(8.dp))
                        Text("Log Out Local Identity")
                    }
                }
            }

            // 2. Mesh Signal Extender Toggle (Meshtastic Mode) + Hop Limit Slider (1-7)
            Card(
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                shape = RoundedCornerShape(20.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(
                    modifier = Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(
                                imageVector = Icons.Default.Hub,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.primary
                            )
                            Spacer(modifier = Modifier.width(10.dp))
                            Column {
                                Text(
                                    text = "Mesh Signal Extender (Meshtastic Mode)",
                                    style = MaterialTheme.typography.titleMedium
                                )
                                Text(
                                    text = if (settings.meshExtenderEnabled) {
                                        "ON: Acts as Wi-Fi repeater node & forwards unseen packets."
                                    } else {
                                        "OFF: Relaying disabled to save battery (direct messages only)."
                                    },
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                        Spacer(modifier = Modifier.width(8.dp))
                        Switch(
                            checked = settings.meshExtenderEnabled,
                            onCheckedChange = onMeshExtenderToggled,
                            modifier = Modifier.testTag("mesh_extender_switch")
                        )
                    }

                    AnimatedVisibility(visible = settings.meshExtenderEnabled) {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Surface(
                                color = StatusMeshReachable.copy(alpha = 0.14f),
                                shape = RoundedCornerShape(12.dp),
                                modifier = Modifier.fillMaxWidth()
                            ) {
                                Row(
                                    modifier = Modifier.padding(12.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Icon(
                                        imageVector = Icons.Default.WarningAmber,
                                        contentDescription = null,
                                        tint = StatusMeshReachable,
                                        modifier = Modifier.size(20.dp)
                                    )
                                    Spacer(modifier = Modifier.width(10.dp))
                                    Text(
                                        text = stringResource(R.string.mesh_relay_warning),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurface
                                    )
                                }
                            }

                            Text(
                                text = "Hop Limit (TTL): ${settings.hopLimit} hops",
                                style = MaterialTheme.typography.titleSmall
                            )
                            Slider(
                                value = settings.hopLimit.toFloat(),
                                onValueChange = { onHopLimitChanged(it.roundToInt()) },
                                valueRange = 1f..7f,
                                steps = 5,
                                modifier = Modifier.testTag("hop_limit_slider")
                            )
                        }
                    }
                }
            }

            // 3. Background Running Toggle & Battery Exemption
            Card(
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                shape = RoundedCornerShape(20.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(
                    modifier = Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(
                                imageVector = Icons.Default.NotificationsActive,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.primary
                            )
                            Spacer(modifier = Modifier.width(10.dp))
                            Column {
                                Text(
                                    text = "Background Running (Foreground Service)",
                                    style = MaterialTheme.typography.titleMedium
                                )
                                Text(
                                    text = if (settings.backgroundRunningEnabled) {
                                        "ON: Keeps Wi-Fi sockets, voice calls & mesh relay alive when minimized."
                                    } else {
                                        "OFF: Immediately stops service & closes Wi-Fi sockets when minimized."
                                    },
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                        Spacer(modifier = Modifier.width(8.dp))
                        Switch(
                            checked = settings.backgroundRunningEnabled,
                            onCheckedChange = onBackgroundRunningToggled,
                            modifier = Modifier.testTag("background_running_switch")
                        )
                    }

                    OutlinedButton(
                        onClick = onRequestIgnoreBatteryOptimizations,
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("request_ignore_battery_opt_button")
                    ) {
                        Text(
                            if (batteryTelemetry.isIgnoringBatteryOptimizations) {
                                "Battery Optimization Ignored (Active)"
                            } else {
                                "Request Ignore Battery Optimizations"
                            }
                        )
                    }
                }
            }

            // 4. App Theme Switcher
            Card(
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                shape = RoundedCornerShape(20.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(
                    modifier = Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(
                            imageVector = Icons.Default.DarkMode,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary
                        )
                        Spacer(modifier = Modifier.width(10.dp))
                        Text(text = "App Theme", style = MaterialTheme.typography.titleMedium)
                    }

                    val modes = listOf(
                        AppThemeMode.LIGHT to "Light",
                        AppThemeMode.DARK to "Dark",
                        AppThemeMode.SYSTEM to "System"
                    )
                    SingleChoiceSegmentedButtonRow(
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("theme_selector")
                    ) {
                        modes.forEachIndexed { index, (mode, label) ->
                            SegmentedButton(
                                selected = settings.themeMode == mode,
                                onClick = { onThemeChanged(mode) },
                                shape = SegmentedButtonDefaults.itemShape(index, modes.size),
                                modifier = Modifier.testTag("theme_option_${mode.name.lowercase()}")
                            ) {
                                Text(label)
                            }
                        }
                    }
                }
            }

            // 5. Radio Duty-Cycle Strategy
            Card(
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                shape = RoundedCornerShape(20.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(
                    modifier = Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(
                            imageVector = Icons.Default.BatterySaver,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary
                        )
                        Spacer(modifier = Modifier.width(10.dp))
                        Text(text = "Wi-Fi Radio Duty-Cycle", style = MaterialTheme.typography.titleMedium)
                    }

                    BatteryPowerProfile.entries.forEach { profile ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .selectable(
                                    selected = settings.powerProfile == profile,
                                    onClick = { onPowerProfileSelected(profile) },
                                    role = Role.RadioButton
                                )
                                .padding(vertical = 6.dp)
                                .testTag("power_profile_${profile.name.lowercase()}"),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            RadioButton(selected = settings.powerProfile == profile, onClick = null)
                            Spacer(modifier = Modifier.width(10.dp))
                            Column {
                                Text(text = profile.title, style = MaterialTheme.typography.titleSmall)
                                Text(
                                    text = profile.description,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                    }

                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)

                    Column {
                        Text(
                            text = "Auto-pause relay below ${settings.autoPauseBelowBatteryPercent}% battery",
                            style = MaterialTheme.typography.titleSmall
                        )
                        Slider(
                            value = settings.autoPauseBelowBatteryPercent.toFloat(),
                            onValueChange = { onAutoPauseChanged(it.roundToInt()) },
                            valueRange = 10f..40f,
                            steps = 5,
                            modifier = Modifier.testTag("battery_threshold_slider")
                        )
                    }
                }
            }

            // 6. OS-Version Runtime Permission Status
            Card(
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                shape = RoundedCornerShape(20.dp),
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(
                    modifier = Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(
                            imageVector = Icons.Default.Security,
                            contentDescription = null,
                            tint = MaterialTheme.colorScheme.primary
                        )
                        Spacer(modifier = Modifier.width(10.dp))
                        Text(
                            text = "Wi-Fi & Voice Permissions (Android ${android.os.Build.VERSION.RELEASE})",
                            style = MaterialTheme.typography.titleMedium
                        )
                    }

                    permissionChecklist.forEach { item ->
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(
                                imageVector = if (item.isGranted) Icons.Default.CheckCircle else Icons.Default.ErrorOutline,
                                contentDescription = if (item.isGranted) "Granted" else "Missing",
                                tint = if (item.isGranted) StatusDirectOnline else MaterialTheme.colorScheme.error,
                                modifier = Modifier.size(18.dp)
                            )
                            Spacer(modifier = Modifier.width(10.dp))
                            Column {
                                Text(item.title, style = MaterialTheme.typography.titleSmall)
                                Text(
                                    item.reason,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                    }

                    if (permissionChecklist.any { !it.isGranted }) {
                        Button(onClick = onRequestPermissions, modifier = Modifier.fillMaxWidth()) {
                            Text("Request Missing Permissions")
                        }
                    }
                }
            }
        }
    }

    if (showEditNameDialog) {
        var newName by rememberSaveable { mutableStateOf(account?.displayName.orEmpty()) }
        AlertDialog(
            onDismissRequest = { showEditNameDialog = false },
            title = { Text("Update Display Name") },
            text = {
                OutlinedTextField(
                    value = newName,
                    onValueChange = { newName = it },
                    label = { Text("Display Name") },
                    singleLine = true,
                    modifier = Modifier
                        .fillMaxWidth()
                        .testTag("dialog_display_name_input")
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        onUpdateDisplayName(newName) { _, msg -> nameFeedback = msg }
                        showEditNameDialog = false
                    }
                ) { Text("Save") }
            },
            dismissButton = {
                TextButton(onClick = { showEditNameDialog = false }) { Text("Cancel") }
            }
        )
    }

    if (showLogoutDialog) {
        AlertDialog(
            onDismissRequest = { showLogoutDialog = false },
            title = { Text("Log Out?") },
            text = {
                Text("Stops Wi-Fi Direct broadcasting and locks your account. Saved offline friends & messages stay safely on this device.")
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showLogoutDialog = false
                        onLogout()
                    }
                ) {
                    Text("Log Out", color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { showLogoutDialog = false }) { Text("Cancel") }
            }
        )
    }
}
