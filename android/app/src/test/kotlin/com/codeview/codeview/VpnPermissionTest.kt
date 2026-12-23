package com.codeview.codeview

import android.app.Activity
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VpnPermissionTest {
    @Test
    fun `only a no to the VPN question counts`() {
        assertTrue(isVpnPermissionDenied(24, Activity.RESULT_CANCELED))
        assertFalse(isVpnPermissionDenied(24, Activity.RESULT_OK))
        // The profile picker, closed without a choice.
        assertFalse(isVpnPermissionDenied(5521, Activity.RESULT_CANCELED))
    }
}
