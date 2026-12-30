package com.streetstracker.auth

import jakarta.servlet.FilterChain
import jakarta.servlet.http.HttpServletRequest
import jakarta.servlet.http.HttpServletResponse
import org.springframework.core.Ordered
import org.springframework.core.annotation.Order
import org.springframework.http.MediaType
import org.springframework.stereotype.Component
import org.springframework.web.filter.OncePerRequestFilter

/**
 * Enforces authentication on all /api/v1/ endpoints except public auth, health, and app version routes.
 */
@Component
@Order(Ordered.LOWEST_PRECEDENCE - 10)
class AuthFilter(
    private val authService: AuthService
) : OncePerRequestFilter() {

    override fun doFilterInternal(
        request: HttpServletRequest,
        response: HttpServletResponse,
        filterChain: FilterChain
    ) {
        if (request.method.equals("OPTIONS", ignoreCase = true) || isPublicPath(request.requestURI)) {
            filterChain.doFilter(request, response)
            return
        }

        val token = AuthRequestHelper.extractToken(request)
        val user = token?.let(authService::findUserByToken)
        if (user == null) {
            val origin = request.getHeader("Origin")
            if (!origin.isNullOrBlank()) {
                response.setHeader("Access-Control-Allow-Origin", origin)
                response.setHeader("Access-Control-Allow-Credentials", "true")
                response.setHeader("Access-Control-Allow-Headers", "Authorization, Content-Type")
                response.setHeader("Vary", "Origin")
            }
            response.setHeader("Cache-Control", "no-store")
            response.setHeader("Pragma", "no-cache")
            response.status = HttpServletResponse.SC_UNAUTHORIZED
            response.contentType = MediaType.APPLICATION_JSON_VALUE
            response.writer.write("""{"error":"Authentication required"}""")
            return
        }

        if (isAdminOnlyPath(request.method, request.requestURI) && !user.role.equals("ADMIN", ignoreCase = true)) {
            val origin = request.getHeader("Origin")
            if (!origin.isNullOrBlank()) {
                response.setHeader("Access-Control-Allow-Origin", origin)
                response.setHeader("Access-Control-Allow-Credentials", "true")
                response.setHeader("Access-Control-Allow-Headers", "Authorization, Content-Type")
                response.setHeader("Vary", "Origin")
            }
            response.setHeader("Cache-Control", "no-store")
            response.status = HttpServletResponse.SC_FORBIDDEN
            response.contentType = MediaType.APPLICATION_JSON_VALUE
            response.writer.write("""{"error":"Admin access required"}""")
            return
        }

        request.setAttribute(AuthRequestHelper.ATTR_USER, user)
        filterChain.doFilter(request, response)
    }

    private fun isAdminOnlyPath(method: String, path: String): Boolean {
        if (path == "/api/v1/admin/config" && method.equals("GET", ignoreCase = true)) return false
        return path.startsWith("/api/v1/admin/") ||
            path.startsWith("/api/v1/osm/") ||
            path.startsWith("/api/v1/import/") ||
            path.startsWith("/api/v1/batch-upload/")
    }

    private fun isPublicPath(path: String): Boolean {
        if (!path.startsWith("/api/v1/")) return true
        return path == "/api/v1/auth/login" ||
            path == "/api/v1/auth/register" ||
            path == "/api/v1/auth/logout" ||
            path == "/api/v1/health" ||
            (path.startsWith("/api/v1/app/") && path != "/api/v1/app/android/build")
    }
}
