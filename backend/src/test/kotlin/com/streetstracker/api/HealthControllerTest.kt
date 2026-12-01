package com.streetstracker.api

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

class HealthControllerTest {

    private val controller = HealthController()

    @Test
    fun `health returns UP status`() {
        val result = controller.health()
        assertEquals("UP", result["status"])
        assertEquals("streets-tracker-backend", result["service"])
    }
}
