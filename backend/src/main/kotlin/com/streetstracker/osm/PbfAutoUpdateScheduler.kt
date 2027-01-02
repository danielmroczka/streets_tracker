package com.streetstracker.osm

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.admin.RuntimeConfigService
import org.slf4j.LoggerFactory
import org.springframework.scheduling.annotation.Scheduled
import org.springframework.stereotype.Component
import java.nio.file.Files
import java.nio.file.Paths
import java.nio.file.StandardOpenOption
import java.time.Instant
import java.time.LocalTime

/**
 * Hourly scheduler that checks downloaded Geofabrik PBF countries for updates
 * when enabled and within the configured [startHour, endHour) maintenance window.
 */
@Component
class PbfAutoUpdateScheduler(
    private val runtimeConfigService: RuntimeConfigService,
    private val geofabrikPbfService: GeofabrikPbfService,
    private val objectMapper: ObjectMapper
) {
    private val log = LoggerFactory.getLogger(javaClass)

    companion object {
        const val KEY_ENABLED = "pbf.autoUpdate.enabled"
        const val KEY_START_HOUR = "pbf.autoUpdate.startHour"
        const val KEY_END_HOUR = "pbf.autoUpdate.endHour"

        fun isWithinWindow(hour: Int, startHour: Int, endHour: Int): Boolean {
            val h = hour.coerceIn(0, 23)
            val s = startHour.coerceIn(0, 23)
            val e = endHour.coerceIn(0, 23)
            return if (s <= e) h in s until e else (h >= s || h < e)
        }
    }

    @Scheduled(cron = "0 0 * * * *")
    fun checkAndQueueUpdates() {
        val enabled = runtimeConfigService.isPbfAutoUpdateEnabled()
        if (!enabled) return

        val startHour = runtimeConfigService.getPbfAutoUpdateStartHour()
        val endHour = runtimeConfigService.getPbfAutoUpdateEndHour()
        val currentHour = LocalTime.now().hour
        if (!isWithinWindow(currentHour, startHour, endHour)) return

        val outdated = geofabrikPbfService.listCountries()
            .filter { it.downloaded && it.updateAvailable && !it.geofabrikUrl.isNullOrBlank() }
        if (outdated.isEmpty()) return

        val queueFile = Paths.get("./data/pbf/valhalla_rebuild_queue.jsonl")
        runCatching {
            Files.createDirectories(queueFile.parent)
            val nowIso = Instant.now().toString()
            val lines = outdated.joinToString("\n", postfix = "\n") { c ->
                objectMapper.writeValueAsString(
                    mapOf(
                        "country" to c.country,
                        "url" to c.geofabrikUrl,
                        "requestedAt" to nowIso,
                        "source" to "scheduler"
                    )
                )
            }
            Files.writeString(
                queueFile,
                lines,
                StandardOpenOption.CREATE,
                StandardOpenOption.APPEND
            )
            log.info("Queued {} outdated PBF countries for Valhalla rebuild", outdated.size)
        }.onFailure { ex ->
            log.warn("Failed to queue PBF updates: {}", ex.message)
        }
    }
}
