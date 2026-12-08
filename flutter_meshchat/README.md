# MeshChat (Cross-Platform Flutter: Android APK + Windows EXE)

Offline, internet-free, router-free, **Wi-Fi ONLY** (strictly zero Bluetooth) mesh messenger inspired by Meshtastic and Messenger.

## Networking Architecture
- **Android <-> Android:** Native `WifiP2pManager` + DNS-SD pre-connect service discovery (`Display Name` & `@username`), TCP port `48210`, UDP port `48211`, voice UDP port `48212`.
- **Android <-> Windows PC & PC <-> PC:** SoftAP / Mobile Hotspot + mDNS (`_meshchat._tcp` via `NsdManager`/`bonsoir`) + multi-subnet UDP broadcast (`192.168.43.255`, `192.168.49.255`, `192.168.137.255`, `255.255.255.255`).
- **Meshtastic-Style Multi-Hop Protocol:** `PacketID` (UUID), `SenderID`, `ReceiverID`, `HopCount` TTL (1-7), ECDH P-256 + AES-256-GCM E2EE, LRU deduplication cache, and Store-and-Forward buffer.

## Build Commands

### 1. Install dependencies
```bash
cd flutter_meshchat
flutter pub get
```

### 2. Build Android APK (Android 8.0 / API 26 to Android 15 / API 35)
```bash
flutter build apk --release
# Output: build/app/outputs/flutter-apk/app-release.apk
```

### 3. Build Windows Executable & One-Click Installer (.exe)
Run on Windows with Visual Studio Desktop C++ tools installed:
```bash
flutter build windows --release
# Standalone app directory: build/windows/x64/runner/Release/
```
Then compile `windows/installer.iss` with Inno Setup 6 to generate `Output/MeshChatSetup.exe` (automatically adds Windows Firewall rules for TCP `48210` and UDP `48211`, `48212`, `5353`).
