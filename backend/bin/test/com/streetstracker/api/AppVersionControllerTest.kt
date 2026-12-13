package com.streetstracker.api

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.nio.file.Files
import java.nio.file.Path

class AppVersionControllerTest {

    @TempDir
    lateinit var tempDir: Path

    @Test
    fun `version reports apkAvailable false when missing and true when present`() {
        val controller = AppVersionController("0.6.0", 6, tempDir.toString())
        val initial = controller.version()
        assertEquals("0.6.0", initial.version)
        assertEquals(6, initial.buildNumber)
        assertFalse(initial.apkAvailable)
        assertEquals(404, controller.downloadLatestApk().statusCode.value())

        val apk = tempDir.resolve("streets-tracker-latest.apk")
        Files.write(apk, byteArrayOf(1, 2, 3))
        val updated = controller.version()
        assertTrue(updated.apkAvailable)
        assertEquals(200, controller.downloadLatestApk().statusCode.value())
    }
}
