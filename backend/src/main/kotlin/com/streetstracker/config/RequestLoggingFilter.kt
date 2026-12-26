package com.streetstracker.config

import com.streetstracker.admin.AppAlertService
import jakarta.servlet.FilterChain
import jakarta.servlet.http.HttpServletRequest
import jakarta.servlet.http.HttpServletResponse
import org.slf4j.LoggerFactory
import org.slf4j.MDC
import org.springframework.core.Ordered
import org.springframework.core.annotation.Order
import org.springframework.stereotype.Component
import org.springframework.web.filter.OncePerRequestFilter
import java.util.UUID

@Component
@Order(Ordered.HIGHEST_PRECEDENCE)
class RequestLoggingFilter(
    private val appAlertService: AppAlertService
) : OncePerRequestFilter() {

    private val log = LoggerFactory.getLogger(javaClass)

    companion object {
        const val REQUEST_ID_HEADER = "X-Request-Id"
        const val MDC_REQUEST_ID = "requestId"
        private const val SLOW_REQUEST_THRESHOLD_MS = 1000L
    }

    override fun shouldNotFilter(request: HttpServletRequest): Boolean {
        val path = request.requestURI
        return path == "/api/v1/health" || path.startsWith("/actuator/") || !path.startsWith("/api/")
    }

    override fun doFilterInternal(
        request: HttpServletRequest,
        response: HttpServletResponse,
        filterChain: FilterChain
    ) {
        val requestId = request.getHeader(REQUEST_ID_HEADER)
            ?.trim()
            ?.takeIf { it.isNotEmpty() && it.length <= 64 }
            ?: UUID.randomUUID().toString().substring(0, 8)

        MDC.put(MDC_REQUEST_ID, requestId)
        response.setHeader(REQUEST_ID_HEADER, requestId)
        response.setHeader("X-Content-Type-Options", "nosniff")
        response.setHeader("X-Frame-Options", "DENY")
        response.setHeader("Cross-Origin-Opener-Policy", "same-origin")
        response.setHeader("Referrer-Policy", "strict-origin-when-cross-origin")

        val startNanos = System.nanoTime()
        try {
            filterChain.doFilter(request, response)
        } finally {
            val elapsedMs = (System.nanoTime() - startNanos) / 1_000_000L
            val status = response.status
            val method = request.method
            val uri = request.requestURI
            when {
                status >= 500 -> {
                    log.error("HTTP {} {} -> {} ({} ms)", method, uri, status, elapsedMs)
                    appAlertService.error("HTTP", "$method $uri -> $status (${elapsedMs}ms)")
                }
                elapsedMs >= SLOW_REQUEST_THRESHOLD_MS -> log.warn("SLOW HTTP {} {} -> {} ({} ms)", method, uri, status, elapsedMs)
                status == 401 -> {
                    log.warn("HTTP {} {} -> {} ({} ms)", method, uri, status, elapsedMs)
                    appAlertService.warn("HTTP", "$method $uri -> 401 (${elapsedMs}ms)")
                }
                status >= 400 -> log.warn("HTTP {} {} -> {} ({} ms)", method, uri, status, elapsedMs)
                else -> log.debug("HTTP {} {} -> {} ({} ms)", method, uri, status, elapsedMs)
            }
            MDC.remove(MDC_REQUEST_ID)
        }
    }
}
