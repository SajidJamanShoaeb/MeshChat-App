package com.example

import android.Manifest
import android.content.Context
import android.os.Build
import androidx.test.core.app.ApplicationProvider
import com.example.permissions.PermissionHelper
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
class ExampleRobolectricTest {

    @Test
    @Config(sdk = [35])
    fun `read app name from context`() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val appName = context.getString(R.string.app_name)
        assertEquals("MeshChat", appName)
    }

    @Test
    @Config(sdk = [Build.VERSION_CODES.O])
    fun `android 8 requests fine location for wifi direct without bluetooth or nearby wifi`() {
        val perms = PermissionHelper.getRequiredWifiMeshPermissions()
        assertTrue(perms.contains(Manifest.permission.ACCESS_FINE_LOCATION))
        assertTrue(perms.contains(Manifest.permission.ACCESS_COARSE_LOCATION))
        assertFalse(perms.contains(Manifest.permission.NEARBY_WIFI_DEVICES))
        assertFalse(perms.any { it.contains("BLUETOOTH") })
    }

    @Test
    @Config(sdk = [Build.VERSION_CODES.S])
    fun `android 12 requests location for wifi p2p and never bluetooth`() {
        val perms = PermissionHelper.getRequiredWifiMeshPermissions()
        assertTrue(perms.contains(Manifest.permission.ACCESS_FINE_LOCATION))
        assertFalse(perms.contains(Manifest.permission.NEARBY_WIFI_DEVICES))
        assertFalse(perms.any { it.contains("BLUETOOTH") })
    }

    @Test
    @Config(sdk = [35])
    fun `android 15 requests nearby wifi devices without location or bluetooth`() {
        val perms = PermissionHelper.getRequiredWifiMeshPermissions()
        assertTrue(perms.contains(Manifest.permission.NEARBY_WIFI_DEVICES))
        assertFalse(perms.contains(Manifest.permission.ACCESS_FINE_LOCATION))
        assertFalse(perms.any { it.contains("BLUETOOTH") })
    }
}
