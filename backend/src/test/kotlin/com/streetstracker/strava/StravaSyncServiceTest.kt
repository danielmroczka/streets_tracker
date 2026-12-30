package com.streetstracker.strava

import com.fasterxml.jackson.databind.ObjectMapper
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Test
import org.mockito.ArgumentMatchers.anyLong
import org.mockito.ArgumentMatchers.anyString
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.jdbc.core.RowMapper
import java.time.Instant

class StravaSyncServiceTest {

    @Test
    fun `ensureValidAccessToken returns existing token when not expired`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val service = StravaSyncService(jdbc, ObjectMapper(), null)

        val futureExpiry = Instant.now().epochSecond + 3600L
        `when`(
            jdbc.queryForObject(
                anyString(),
                org.mockito.ArgumentMatchers.any<RowMapper<Map<String, Any?>>>(),
                anyLong()
            )
        ).thenReturn(
            mapOf(
                "access" to "valid-token",
                "refresh" to "refresh-token",
                "clientId" to "12345",
                "clientSecret" to "secret",
                "expiresAt" to futureExpiry
            )
        )

        val token = service.ensureValidAccessToken(userId = 42L)
        assertEquals("valid-token", token)
    }

    @Test
    fun `exchangeAuthorizationCode rejects missing or unknown state`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val service = StravaSyncService(jdbc, ObjectMapper(), null)

        assertFalse(service.exchangeAuthorizationCode(code = "abc", state = null))
        assertFalse(service.exchangeAuthorizationCode(code = "abc", state = "invalid-state"))
    }
}
