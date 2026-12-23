package com.streetstracker.admin

import org.springframework.stereotype.Service
import java.time.Instant
import java.util.ArrayDeque

enum class AlertLevel {
    INFO,
    WARN,
    ERROR
}

data class AppAlertDto(
    val timestamp: String,
    val level: AlertLevel,
    val component: String,
    val message: String
)

/**
 * Thread-safe bounded ring buffer capturing recent pipeline and backend alerts
 * so warnings and errors are visible in the UI and MCP without tailing server logs.
 */
@Service
class AppAlertService {
    private val maxEntries = 50
    private val buffer = ArrayDeque<AppAlertDto>(maxEntries)

    fun record(level: AlertLevel, component: String, message: String) {
        val alert = AppAlertDto(
            timestamp = Instant.now().toString(),
            level = level,
            component = component,
            message = message
        )
        synchronized(buffer) {
            if (buffer.size >= maxEntries) {
                buffer.removeFirst()
            }
            buffer.addLast(alert)
        }
    }

    fun warn(component: String, message: String) = record(AlertLevel.WARN, component, message)

    fun error(component: String, message: String) = record(AlertLevel.ERROR, component, message)

    fun info(component: String, message: String) = record(AlertLevel.INFO, component, message)

    fun listRecent(limit: Int = 50): List<AppAlertDto> {
        val safeLimit = limit.coerceIn(1, maxEntries)
        return synchronized(buffer) {
            buffer.toList().asReversed().take(safeLimit)
        }
    }

    fun clear() {
        synchronized(buffer) {
            buffer.clear()
        }
    }
}
