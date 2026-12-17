package com.meshchat.app

import android.app.PendingIntent
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import io.flutter.plugin.common.EventChannel
import java.util.UUID

class BleWakeupReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context?, intent: Intent?) {
        val ctx = context ?: return
        if (intent == null) return

        val results: List<ScanResult> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(
                BluetoothLeScanner.EXTRA_LIST_SCAN_RESULT,
                ScanResult::class.java
            ) ?: emptyList()
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra<ScanResult>(
                BluetoothLeScanner.EXTRA_LIST_SCAN_RESULT
            ) ?: emptyList()
        }

        if (results.isEmpty()) return

        var highestFlag = 0
        var bestPeerTag = ""
        var bestRssi = -70
        var bestAddr = ""

        for (res in results) {
            val record = res.scanRecord ?: continue
            val mfg = record.getManufacturerSpecificData(MESH_COMPANY_ID)
            var flag = 0
            var tag = ""

            if (mfg != null && mfg.size >= 2 && mfg[0] == MAGIC_BYTE) {
                flag = mfg[1].toInt() and 0xFF
                if (mfg.size > 2) {
                    tag = String(mfg, 2, mfg.size - 2, Charsets.UTF_8)
                        .trim()
                        .lowercase()
                }
            } else {
                val svcBytes = record.getServiceData(ParcelUuid(SERVICE_UUID))
                if (svcBytes != null && svcBytes.size >= 2 && svcBytes[0] == MAGIC_BYTE) {
                    flag = svcBytes[1].toInt() and 0xFF
                    if (svcBytes.size > 2) {
                        tag = String(svcBytes, 2, svcBytes.size - 2, Charsets.UTF_8)
                            .trim()
                            .lowercase()
                    }
                }
            }

            if (flag >= 1 && flag >= highestFlag) {
                highestFlag = flag
                bestPeerTag = tag
                bestRssi = res.rssi
                bestAddr = res.device?.address.orEmpty()
            }
        }

        if (highestFlag <= 0) return

        val kind = when (highestFlag) {
            FLAG_SOS -> "sos"
            FLAG_CALL -> "call"
            FLAG_MEDIA -> "media"
            else -> "chat"
        }

        MeshBackgroundService.pulseWakeupTransfer(
            context = ctx,
            reason = kind.uppercase()
        )
        if (!MeshBackgroundService.isFlutterUiActive &&
            (kind == "sos" || kind == "call")
        ) {
            MeshBackgroundService.notifyBleWakeupAlert(ctx, kind, bestPeerTag)
        }

        val payload = mapOf(
            "event" to "bleHardwareWakeup",
            "flag" to highestFlag,
            "kind" to kind,
            "peerTag" to bestPeerTag,
            "deviceId" to bestAddr,
            "rssi" to bestRssi,
            "timestampMs" to System.currentTimeMillis()
        )
        dispatchToFlutter(payload)
    }

    companion object {
        const val ACTION_BLE_WAKEUP = "com.meshchat.app.ACTION_BLE_HARDWARE_WAKEUP"
        const val MESH_COMPANY_ID = 0x4D43
        const val MAGIC_BYTE: Byte = 0x4D
        const val FLAG_IDLE = 0
        const val FLAG_CHAT = 1
        const val FLAG_MEDIA = 2
        const val FLAG_CALL = 3
        const val FLAG_SOS = 4

        val SERVICE_UUID: UUID = UUID.fromString("6d657368-0000-1000-8000-00805f9b34fb")
        private const val PENDING_INTENT_REQ = 4891

        private val mainHandler = Handler(Looper.getMainLooper())
        @Volatile
        var eventSink: EventChannel.EventSink? = null
        @Volatile
        private var pendingEvent: Map<String, Any>? = null

        fun attachEventSink(sink: EventChannel.EventSink?) {
            eventSink = sink
            if (sink != null) {
                val queued = pendingEvent
                pendingEvent = null
                if (queued != null) {
                    mainHandler.post { runCatching { sink.success(queued) } }
                }
            }
        }

        fun dispatchToFlutter(event: Map<String, Any>) {
            val sink = eventSink
            if (sink != null) {
                mainHandler.post { runCatching { sink.success(event) } }
            } else {
                pendingEvent = event
            }
        }

        fun buildPendingIntent(context: Context): PendingIntent {
            val intent = Intent(context, BleWakeupReceiver::class.java).apply {
                action = ACTION_BLE_WAKEUP
            }
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            return PendingIntent.getBroadcast(context, PENDING_INTENT_REQ, intent, flags)
        }

        fun buildHardwareOffloadFilters(): List<ScanFilter> {
            val uuid = ParcelUuid(SERVICE_UUID)
            val mask = byteArrayOf(0xFF.toByte(), 0xFF.toByte())
            return listOf(FLAG_CHAT, FLAG_MEDIA, FLAG_CALL, FLAG_SOS).map { flag ->
                ScanFilter.Builder()
                    .setServiceUuid(uuid)
                    .setManufacturerData(
                        MESH_COMPANY_ID,
                        byteArrayOf(MAGIC_BYTE, flag.toByte()),
                        mask
                    )
                    .build()
            }
        }

        fun buildLowPowerSettings(): ScanSettings {
            val builder = ScanSettings.Builder()
                .setScanMode(ScanSettings.SCAN_MODE_LOW_POWER)
                .setReportDelay(0L)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                builder.setLegacy(true)
            }
            return builder.build()
        }
    }
}
