package com.example.ui.navigation

import android.Manifest
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Chat
import androidx.compose.material.icons.automirrored.outlined.Chat
import androidx.compose.material.icons.filled.Hub
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.outlined.Hub
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation.NavDestination.Companion.hasRoute
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import com.example.R
import com.example.permissions.PermissionHelper
import com.example.ui.screens.AuthScreen
import com.example.ui.screens.ChatScreen
import com.example.ui.screens.ChatsListScreen
import com.example.ui.screens.MeshMonitorScreen
import com.example.ui.screens.SettingsScreen
import com.example.ui.screens.VoiceCallOverlay
import com.example.ui.viewmodel.MainViewModel
import kotlinx.serialization.Serializable

@Serializable
data object AuthRoute

@Serializable
data object ChatsRoute

@Serializable
data object MeshRoute

@Serializable
data object SettingsRoute

@Serializable
data class ChatDetailRoute(val peerUsername: String)

private data class TopLevelTab(
    val route: Any,
    val labelRes: Int,
    val selectedIcon: ImageVector,
    val unselectedIcon: ImageVector,
    val testTag: String
)

@Composable
fun MeshChatRoot(viewModel: MainViewModel) {
    val context = LocalContext.current
    val navController = rememberNavController()

    val activeUsername by viewModel.activeUsername.collectAsStateWithLifecycle()
    val activeAccount by viewModel.activeAccount.collectAsStateWithLifecycle()
    val authUiState by viewModel.authUiState.collectAsStateWithLifecycle()
    val peers by viewModel.peers.collectAsStateWithLifecycle()
    val meshState by viewModel.meshNetworkState.collectAsStateWithLifecycle()
    val batteryTelemetry by viewModel.batteryTelemetry.collectAsStateWithLifecycle()
    val settings by viewModel.settings.collectAsStateWithLifecycle()
    val voiceCallState by viewModel.voiceCallState.collectAsStateWithLifecycle()

    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestMultiplePermissions()
    ) { _ ->
        viewModel.onPermissionsUpdated()
    }

    val incomingCallMicLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission()
    ) { _ ->
        // Accept call even if mic denied (user can still hear remote audio; sender gracefully skips AudioRecord)
        viewModel.acceptVoiceCall()
    }

    val requestAllWifiPermissions = {
        permissionLauncher.launch(PermissionHelper.getStartupPermissionsToRequest().toTypedArray())
    }

    LaunchedEffect(activeUsername) {
        if (activeUsername == null) {
            navController.navigate(AuthRoute) {
                popUpTo(0) { inclusive = true }
            }
        } else {
            val currentIsAuth = navController.currentBackStackEntry?.destination?.hasRoute<AuthRoute>() == true
            if (currentIsAuth || navController.currentBackStackEntry == null) {
                navController.navigate(ChatsRoute) {
                    popUpTo(0) { inclusive = true }
                }
            }
            if (!PermissionHelper.hasWifiMeshPermissions(context)) {
                requestAllWifiPermissions()
            } else {
                viewModel.onPermissionsUpdated()
            }
        }
    }

    val topTabs = listOf(
        TopLevelTab(
            route = ChatsRoute,
            labelRes = R.string.tab_chats,
            selectedIcon = Icons.AutoMirrored.Filled.Chat,
            unselectedIcon = Icons.AutoMirrored.Outlined.Chat,
            testTag = "nav_tab_chats"
        ),
        TopLevelTab(
            route = MeshRoute,
            labelRes = R.string.tab_mesh,
            selectedIcon = Icons.Filled.Hub,
            unselectedIcon = Icons.Outlined.Hub,
            testTag = "nav_tab_mesh"
        ),
        TopLevelTab(
            route = SettingsRoute,
            labelRes = R.string.tab_settings,
            selectedIcon = Icons.Filled.Settings,
            unselectedIcon = Icons.Outlined.Settings,
            testTag = "nav_tab_settings"
        )
    )

    val backStackEntry by navController.currentBackStackEntryAsState()
    val currentDestination = backStackEntry?.destination
    val showTopLevelChrome = activeUsername != null && (
        currentDestination?.hasRoute<ChatsRoute>() == true ||
            currentDestination?.hasRoute<MeshRoute>() == true ||
            currentDestination?.hasRoute<SettingsRoute>() == true
        )

    Box(modifier = Modifier.fillMaxSize()) {
        BoxWithConstraints(modifier = Modifier.fillMaxSize()) {
            val useNavigationRail = maxWidth >= 600.dp

            Scaffold(
                contentWindowInsets = WindowInsets.safeDrawing,
                bottomBar = {
                    if (showTopLevelChrome && !useNavigationRail) {
                        NavigationBar {
                            topTabs.forEach { tab ->
                                val selected = when (tab.route) {
                                    is ChatsRoute -> currentDestination?.hasRoute<ChatsRoute>() == true
                                    is MeshRoute -> currentDestination?.hasRoute<MeshRoute>() == true
                                    is SettingsRoute -> currentDestination?.hasRoute<SettingsRoute>() == true
                                    else -> false
                                }
                                NavigationBarItem(
                                    selected = selected,
                                    onClick = {
                                        navController.navigate(tab.route) {
                                            popUpTo(navController.graph.findStartDestination().id) {
                                                saveState = true
                                            }
                                            launchSingleTop = true
                                            restoreState = true
                                        }
                                    },
                                    icon = {
                                        Icon(
                                            imageVector = if (selected) tab.selectedIcon else tab.unselectedIcon,
                                            contentDescription = stringResource(tab.labelRes)
                                        )
                                    },
                                    label = { Text(stringResource(tab.labelRes)) },
                                    modifier = Modifier.testTag(tab.testTag)
                                )
                            }
                        }
                    }
                }
            ) { innerPadding ->
                Row(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(innerPadding)
                ) {
                    if (showTopLevelChrome && useNavigationRail) {
                        NavigationRail {
                            topTabs.forEach { tab ->
                                val selected = when (tab.route) {
                                    is ChatsRoute -> currentDestination?.hasRoute<ChatsRoute>() == true
                                    is MeshRoute -> currentDestination?.hasRoute<MeshRoute>() == true
                                    is SettingsRoute -> currentDestination?.hasRoute<SettingsRoute>() == true
                                    else -> false
                                }
                                NavigationRailItem(
                                    selected = selected,
                                    onClick = {
                                        navController.navigate(tab.route) {
                                            popUpTo(navController.graph.findStartDestination().id) {
                                                saveState = true
                                            }
                                            launchSingleTop = true
                                            restoreState = true
                                        }
                                    },
                                    icon = {
                                        Icon(
                                            imageVector = if (selected) tab.selectedIcon else tab.unselectedIcon,
                                            contentDescription = stringResource(tab.labelRes)
                                        )
                                    },
                                    label = { Text(stringResource(tab.labelRes)) },
                                    modifier = Modifier.testTag(tab.testTag)
                                )
                            }
                        }
                    }

                    NavHost(
                        navController = navController,
                        startDestination = if (activeUsername == null) AuthRoute else ChatsRoute,
                        modifier = Modifier.weight(1f)
                    ) {
                        composable<AuthRoute> {
                            AuthScreen(
                                uiState = authUiState,
                                onRegister = viewModel::register,
                                onLogin = viewModel::login,
                                onClearError = viewModel::clearAuthError
                            )
                        }

                        composable<ChatsRoute> {
                            ChatsListScreen(
                                account = activeAccount,
                                peers = peers,
                                meshState = meshState,
                                onOpenChat = { peerUsername ->
                                    navController.navigate(ChatDetailRoute(peerUsername))
                                },
                                onConnectWifiPeer = viewModel::connectWifiDirectPeer,
                                onToggleFriend = viewModel::toggleFriend,
                                onRequestPermissions = requestAllWifiPermissions,
                                onTriggerScan = viewModel::triggerScanBurst
                            )
                        }

                        composable<MeshRoute> {
                            MeshMonitorScreen(
                                localUsername = activeUsername.orEmpty(),
                                meshState = meshState,
                                batteryTelemetry = batteryTelemetry,
                                settings = settings
                            )
                        }

                        composable<SettingsRoute> {
                            SettingsScreen(
                                account = activeAccount,
                                settings = settings,
                                batteryTelemetry = batteryTelemetry,
                                onThemeChanged = viewModel::setThemeMode,
                                onMeshExtenderToggled = viewModel::setMeshExtenderEnabled,
                                onHopLimitChanged = viewModel::setHopLimit,
                                onBackgroundRunningToggled = viewModel::setBackgroundRunningEnabled,
                                onPowerProfileSelected = viewModel::setPowerProfile,
                                onAutoPauseChanged = viewModel::setAutoPauseBatteryPercent,
                                onUpdateDisplayName = viewModel::updateDisplayName,
                                onRequestIgnoreBatteryOptimizations = {
                                    val launched = runCatching {
                                        context.startActivity(viewModel.getRequestIgnoreBatteryOptimizationIntent())
                                    }.isSuccess
                                    if (!launched) {
                                        runCatching {
                                            context.startActivity(viewModel.getBatterySettingsFallbackIntent())
                                        }
                                    }
                                },
                                onRequestPermissions = requestAllWifiPermissions,
                                onLogout = viewModel::logout
                            )
                        }

                        composable<ChatDetailRoute> { entry ->
                            val route = entry.toRoute<ChatDetailRoute>()
                            val peer by viewModel.observePeer(route.peerUsername)
                                .collectAsStateWithLifecycle(initialValue = null)
                            val messages by viewModel.observeConversation(route.peerUsername)
                                .collectAsStateWithLifecycle(initialValue = emptyList())

                            ChatScreen(
                                peerUsername = route.peerUsername,
                                peer = peer,
                                messages = messages,
                                themeMode = settings.themeMode,
                                onOpen = { viewModel.openChat(route.peerUsername) },
                                onClose = { viewModel.closeChat() },
                                onBack = { navController.popBackStack() },
                                onSendText = { content ->
                                    viewModel.sendTextMessage(route.peerUsername, content)
                                },
                                onSendImage = { uri ->
                                    viewModel.sendImageMessage(route.peerUsername, uri)
                                },
                                onStartVoiceCall = viewModel::startVoiceCall
                            )
                        }
                    }
                }
            }
        }

        VoiceCallOverlay(
            callState = voiceCallState,
            onAccept = {
                if (PermissionHelper.hasRecordAudioPermission(context)) {
                    viewModel.acceptVoiceCall()
                } else {
                    incomingCallMicLauncher.launch(Manifest.permission.RECORD_AUDIO)
                }
            },
            onDecline = viewModel::declineVoiceCall,
            onEnd = viewModel::endVoiceCall,
            onToggleMute = viewModel::toggleCallMute,
            onToggleSpeaker = viewModel::toggleCallSpeaker
        )
    }
}
