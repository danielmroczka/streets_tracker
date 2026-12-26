package com.streetstracker.config

import com.streetstracker.api.GlobalExceptionHandler
import com.streetstracker.admin.AppAlertService
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import org.slf4j.MDC
import org.springframework.http.HttpStatus
import org.springframework.mock.web.MockFilterChain
import org.springframework.mock.web.MockHttpServletRequest
import org.springframework.mock.web.MockHttpServletResponse

class ObservabilityTest {

    @Test
    fun `RequestLoggingFilter propagates X-Request-Id and clears MDC`() {
        val filter = RequestLoggingFilter(AppAlertService())
        val req = MockHttpServletRequest("GET", "/api/v1/cities/coverage")
        req.addHeader(RequestLoggingFilter.REQUEST_ID_HEADER, "req-test-123")
        val res = MockHttpServletResponse()
        var capturedMdc: String? = null

        filter.doFilter(req, res) { _, _ ->
            capturedMdc = MDC.get(RequestLoggingFilter.MDC_REQUEST_ID)
        }

        assertEquals("req-test-123", capturedMdc)
        assertEquals("req-test-123", res.getHeader(RequestLoggingFilter.REQUEST_ID_HEADER))
        assertNull(MDC.get(RequestLoggingFilter.MDC_REQUEST_ID))
    }

    @Test
    fun `RequestLoggingFilter generates X-Request-Id when missing`() {
        val filter = RequestLoggingFilter(AppAlertService())
        val req = MockHttpServletRequest("GET", "/api/v1/activities")
        val res = MockHttpServletResponse()

        filter.doFilter(req, res, MockFilterChain())

        val generated = res.getHeader(RequestLoggingFilter.REQUEST_ID_HEADER)
        assertNotNull(generated)
        assertEquals(8, generated?.length)
        assertNull(MDC.get(RequestLoggingFilter.MDC_REQUEST_ID))
    }

    @Test
    fun `GlobalExceptionHandler returns structured JSON for 400 and 404`() {
        val handler = GlobalExceptionHandler()
        val req = MockHttpServletRequest("GET", "/api/v1/activities/999")
        MDC.put(RequestLoggingFilter.MDC_REQUEST_ID, "err-42")
        try {
            val bad = handler.handleBadRequest(IllegalArgumentException("bad param"), req)
            assertEquals(HttpStatus.BAD_REQUEST, bad.statusCode)
            assertEquals("bad param", bad.body?.message)
            assertEquals("err-42", bad.body?.requestId)

            val missing = handler.handleNotFound(NoSuchElementException("not found"), req)
            assertEquals(HttpStatus.NOT_FOUND, missing.statusCode)
            assertEquals("not found", missing.body?.message)
        } finally {
            MDC.clear()
        }
    }
}
