package com.streetstracker.api

import com.streetstracker.config.RequestLoggingFilter
import jakarta.servlet.http.HttpServletRequest
import org.slf4j.LoggerFactory
import org.slf4j.MDC
import org.springframework.http.HttpStatus
import org.springframework.http.MediaType
import org.springframework.http.ResponseEntity
import org.springframework.http.converter.HttpMessageNotReadableException
import org.springframework.web.HttpRequestMethodNotSupportedException
import org.springframework.web.bind.annotation.ExceptionHandler
import org.springframework.web.bind.annotation.RestControllerAdvice
import java.io.IOException
import java.time.Instant

data class ApiErrorResponse(
    val timestamp: String,
    val status: Int,
    val error: String,
    val message: String,
    val path: String,
    val requestId: String?
)

@RestControllerAdvice
class GlobalExceptionHandler {

    private val log = LoggerFactory.getLogger(javaClass)

    @ExceptionHandler(IllegalArgumentException::class)
    fun handleBadRequest(ex: IllegalArgumentException, request: HttpServletRequest): ResponseEntity<ApiErrorResponse> {
        log.warn("Bad request on {} {}: {}", request.method, request.requestURI, ex.message)
        return build(HttpStatus.BAD_REQUEST, ex.message ?: "Invalid request", request)
    }

    @ExceptionHandler(NoSuchElementException::class)
    fun handleNotFound(ex: NoSuchElementException, request: HttpServletRequest): ResponseEntity<ApiErrorResponse> {
        log.warn("Resource not found on {} {}: {}", request.method, request.requestURI, ex.message)
        return build(HttpStatus.NOT_FOUND, ex.message ?: "Resource not found", request)
    }

    @ExceptionHandler(HttpRequestMethodNotSupportedException::class)
    fun handleMethodNotAllowed(
        ex: HttpRequestMethodNotSupportedException,
        request: HttpServletRequest
    ): ResponseEntity<ApiErrorResponse> {
        log.warn("Method not allowed on {} {}: {}", request.method, request.requestURI, ex.message)
        return build(HttpStatus.METHOD_NOT_ALLOWED, ex.message ?: "Method not allowed", request)
    }

    @ExceptionHandler(
        org.springframework.web.bind.MissingServletRequestParameterException::class,
        org.springframework.web.method.annotation.MethodArgumentTypeMismatchException::class
    )
    fun handleInvalidParam(ex: Exception, request: HttpServletRequest): ResponseEntity<ApiErrorResponse> {
        log.warn("Invalid request parameter on {} {}: {}", request.method, request.requestURI, ex.message)
        return build(HttpStatus.BAD_REQUEST, ex.message ?: "Invalid request parameter", request)
    }

    @ExceptionHandler(HttpMessageNotReadableException::class)
    fun handleUnreadableMessage(
        ex: HttpMessageNotReadableException,
        request: HttpServletRequest
    ): ResponseEntity<ApiErrorResponse> {
        log.warn("Malformed request body on {} {}: {}", request.method, request.requestURI, ex.message)
        return build(HttpStatus.BAD_REQUEST, "Malformed JSON request body", request)
    }

    @ExceptionHandler(IOException::class)
    fun handleIo(ex: IOException, request: HttpServletRequest): ResponseEntity<ApiErrorResponse>? {
        // Client disconnects on SSE/streaming endpoints are expected and should not pollute error logs
        val msg = ex.message.orEmpty()
        if (msg.contains("Broken pipe", ignoreCase = true) || msg.contains("Connection reset", ignoreCase = true)) {
            log.debug("Client disconnected during {} {}: {}", request.method, request.requestURI, msg)
            return null
        }
        log.error("I/O error on {} {}", request.method, request.requestURI, ex)
        return build(HttpStatus.INTERNAL_SERVER_ERROR, "I/O error while processing request", request)
    }

    @ExceptionHandler(Exception::class)
    fun handleUnexpected(ex: Exception, request: HttpServletRequest): ResponseEntity<ApiErrorResponse>? {
        val accept = request.getHeader("Accept").orEmpty()
        if (accept.contains("text/event-stream", ignoreCase = true) && !accept.contains("application/json", ignoreCase = true)) {
            log.warn("Unhandled exception on SSE {} {}: {}", request.method, request.requestURI, ex.message)
            return null
        }
        log.error("Unhandled exception on {} {}", request.method, request.requestURI, ex)
        return build(HttpStatus.INTERNAL_SERVER_ERROR, "Internal server error", request)
    }

    private fun build(
        status: HttpStatus,
        message: String,
        request: HttpServletRequest
    ): ResponseEntity<ApiErrorResponse> =
        ResponseEntity.status(status)
            .contentType(MediaType.APPLICATION_JSON)
            .body(
                ApiErrorResponse(
                    timestamp = Instant.now().toString(),
                    status = status.value(),
                    error = status.reasonPhrase,
                    message = message,
                    path = request.requestURI,
                    requestId = MDC.get(RequestLoggingFilter.MDC_REQUEST_ID)
                )
            )
}
