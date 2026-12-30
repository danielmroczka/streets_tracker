package com.streetstracker.auth

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`
import org.springframework.mock.web.MockFilterChain
import org.springframework.mock.web.MockHttpServletRequest
import org.springframework.mock.web.MockHttpServletResponse

class AuthFilterTest {

    @Test
    fun `allows public auth and health endpoints without token`() {
        val authService = mock(AuthService::class.java)
        val filter = AuthFilter(authService)

        for (path in listOf("/api/v1/auth/login", "/api/v1/auth/register", "/api/v1/auth/logout", "/api/v1/health", "/api/v1/app/version")) {
            val req = MockHttpServletRequest("GET", path)
            val res = MockHttpServletResponse()
            val chain = MockFilterChain()
            filter.doFilter(req, res, chain)
            assertEquals(200, res.status)
        }
    }

    @Test
    fun `rejects protected endpoint without valid token with 401`() {
        val authService = mock(AuthService::class.java)
        val filter = AuthFilter(authService)

        val req = MockHttpServletRequest("GET", "/api/v1/activities")
        val res = MockHttpServletResponse()
        val chain = MockFilterChain()
        filter.doFilter(req, res, chain)

        assertEquals(401, res.status)
    }

    @Test
    fun `allows protected endpoint with valid bearer token`() {
        val authService = mock(AuthService::class.java)
        val user = UserDto(id = 1L, username = "admin", role = "ADMIN", enabled = true, createdAt = "2026-12-25T00:00:00Z")
        `when`(authService.findUserByToken("valid-token")).thenReturn(user)
        val filter = AuthFilter(authService)

        val req = MockHttpServletRequest("GET", "/api/v1/activities")
        req.addHeader("Authorization", "Bearer valid-token")
        val res = MockHttpServletResponse()
        val chain = MockFilterChain()
        filter.doFilter(req, res, chain)

        assertEquals(200, res.status)
        assertEquals(user, req.getAttribute(AuthRequestHelper.ATTR_USER))
    }

    @Test
    fun `rejects non-admin user from admin-only endpoints with 403 while allowing GET config`() {
        val authService = mock(AuthService::class.java)
        val regularUser = UserDto(id = 2L, username = "walker", role = "USER", enabled = true, createdAt = "2026-12-25T00:00:00Z")
        `when`(authService.findUserByToken("user-token")).thenReturn(regularUser)
        val filter = AuthFilter(authService)

        for ((method, path) in listOf(
            "PUT" to "/api/v1/admin/config",
            "GET" to "/api/v1/admin/tasks",
            "POST" to "/api/v1/osm/import",
            "POST" to "/api/v1/batch-upload/enqueue"
        )) {
            val req = MockHttpServletRequest(method, path)
            req.addHeader("Authorization", "Bearer user-token")
            val res = MockHttpServletResponse()
            filter.doFilter(req, res, MockFilterChain())
            assertEquals(403, res.status, "Expected 403 for $method $path")
        }

        val configReq = MockHttpServletRequest("GET", "/api/v1/admin/config")
        configReq.addHeader("Authorization", "Bearer user-token")
        val configRes = MockHttpServletResponse()
        filter.doFilter(configReq, configRes, MockFilterChain())
        assertEquals(200, configRes.status)
    }
}
