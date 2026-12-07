package com.streetstracker.osm

import org.slf4j.LoggerFactory
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.scheduling.annotation.Scheduled
import org.springframework.stereotype.Service
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

data class JobStatusDto(
    val jobType: String,
    val running: Boolean,
    val paused: Boolean,
    val mode: String,
    val processed: Int,
    val total: Int,
    val succeeded: Int,
    val currentItem: String?,
    val lastError: String? = null
)

@Service
class CitySegmentImportService(
    private val jdbcTemplate: JdbcTemplate,
    private val osmImportService: OsmImportService
) {
    private val log = LoggerFactory.getLogger(javaClass)

    private val running = AtomicBoolean(false)
    private val paused = AtomicBoolean(false)
    private val processed = AtomicInteger(0)
    private val total = AtomicInteger(0)
    private val succeeded = AtomicInteger(0)
    @Volatile private var currentMode = "incremental"
    @Volatile private var currentCity: String? = null
    @Volatile private var lastError: String? = null

    @Scheduled(cron = "0 0 3 * * *")
    fun nightlyIncrementalImport() {
        if (!running.get()) {
            log.info("Starting nightly incremental city segment import...")
            start("incremental")
        }
    }

    fun getStatus(): JobStatusDto = JobStatusDto(
        jobType = "segment_import",
        running = running.get(),
        paused = paused.get(),
        mode = currentMode,
        processed = processed.get(),
        total = total.get(),
        succeeded = succeeded.get(),
        currentItem = currentCity,
        lastError = lastError
    )

    fun start(mode: String = "incremental", cityId: Long? = null): JobStatusDto {
        if (!running.compareAndSet(false, true)) {
            return getStatus()
        }
        paused.set(false)
        currentMode = mode
        lastError = null

        Thread.startVirtualThread {
            try {
                val cities = if (cityId != null) {
                    jdbcTemplate.query(
                        "SELECT id, name, country FROM cities WHERE id = ?",
                        { rs, _ -> Triple(rs.getLong("id"), rs.getString("name"), rs.getString("country")) },
                        cityId
                    )
                } else if (mode == "force") {
                    jdbcTemplate.query(
                        "SELECT id, name, country FROM cities ORDER BY id",
                        { rs, _ -> Triple(rs.getLong("id"), rs.getString("name"), rs.getString("country")) }
                    )
                } else {
                    jdbcTemplate.query(
                        """
                        SELECT c.id, c.name, c.country
                        FROM cities c
                        WHERE NOT EXISTS (SELECT 1 FROM streets s WHERE s.city_id = c.id)
                        ORDER BY c.id
                        """.trimIndent(),
                        { rs, _ -> Triple(rs.getLong("id"), rs.getString("name"), rs.getString("country")) }
                    )
                }

                total.set(cities.size)
                processed.set(0)
                succeeded.set(0)
                currentCity = null

                for ((_, name, country) in cities) {
                    while (paused.get() && running.get()) {
                        Thread.sleep(250)
                    }
                    if (!running.get()) break

                    currentCity = name
                    runCatching {
                        osmImportService.importCityStreets(name, country, fastOnly = false)
                    }.onSuccess {
                        succeeded.incrementAndGet()
                    }.onFailure { ex ->
                        lastError = "$name: ${ex.message}"
                        log.warn("Segment import failed for '{}': {}", name, ex.message)
                    }
                    processed.incrementAndGet()
                }
            } catch (ex: Exception) {
                lastError = ex.message
                log.error("CitySegmentImportService failed: {}", ex.message, ex)
            } finally {
                currentCity = null
                paused.set(false)
                running.set(false)
            }
        }
        return getStatus()
    }

    fun pause(): JobStatusDto {
        if (running.get()) paused.set(true)
        return getStatus()
    }

    fun resume(): JobStatusDto {
        paused.set(false)
        return getStatus()
    }

    fun stop(): JobStatusDto {
        running.set(false)
        paused.set(false)
        return getStatus()
    }

    fun restart(mode: String = currentMode): JobStatusDto {
        stop()
        Thread.sleep(300)
        return start(mode)
    }
}
