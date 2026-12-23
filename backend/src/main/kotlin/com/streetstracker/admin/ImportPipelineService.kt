package com.streetstracker.admin

import com.streetstracker.coverage.StreetCoverageService
import com.streetstracker.events.ActivitiesImportedEvent
import com.streetstracker.osm.CityAutoDiscoveryService
import com.streetstracker.osm.GeofabrikPbfService
import org.slf4j.LoggerFactory
import org.springframework.beans.factory.annotation.Value
import org.springframework.context.event.EventListener
import org.springframework.stereotype.Service
import java.time.Instant
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

data class ImportPipelineStatusDto(
    val running: Boolean,
    val pendingActivitiesCount: Int,
    val lastStage: String,
    val lastRunAt: String?,
    val lastError: String?,
    val suggestedPbfCountries: List<String>
)

/**
 * Single sequential coordinator for post-import processing:
 * 1. Debounces burst ActivitiesImportedEvent notifications.
 * 2. Runs city auto-discovery once.
 * 3. Computes PBF download suggestions for countries missing a local .pbf.
 * 4. Triggers incremental street coverage recalculation (onlyMissing = true) if not already running.
 */
@Service
class ImportPipelineService(
    private val cityAutoDiscoveryService: CityAutoDiscoveryService,
    private val streetCoverageService: StreetCoverageService,
    private val geofabrikPbfService: GeofabrikPbfService,
    private val appAlertService: AppAlertService,
    @param:Value("\${streets-tracker.pipeline.debounce-seconds:5}")
    private val debounceSeconds: Long = 5L
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val scheduler = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "import-pipeline").apply { isDaemon = true }
    }
    private val lock = Any()
    private val pendingIds = mutableSetOf<Long>()
    private var scheduledTask: ScheduledFuture<*>? = null

    private val running = AtomicBoolean(false)
    private val lastStage = AtomicReference("IDLE")
    private val lastRunAt = AtomicReference<String?>(null)
    private val lastError = AtomicReference<String?>(null)
    private val suggestedPbfCountries = AtomicReference<List<String>>(emptyList())

    @EventListener
    fun onActivitiesImported(event: ActivitiesImportedEvent) {
        if (event.activityIds.isEmpty()) return
        synchronized(lock) {
            pendingIds.addAll(event.activityIds)
            scheduledTask?.cancel(false)
            scheduledTask = scheduler.schedule(
                { runPipeline() },
                debounceSeconds.coerceAtLeast(0L),
                TimeUnit.SECONDS
            )
        }
        log.info(
            "Queued {} imported activities for post-import pipeline (debounce={}s)",
            event.activityIds.size,
            debounceSeconds
        )
    }

    fun runPipeline() {
        if (!running.compareAndSet(false, true)) {
            return
        }
        val batchIds = synchronized(lock) {
            val copy = pendingIds.toList()
            pendingIds.clear()
            copy
        }
        lastError.set(null)
        try {
            lastStage.set("DISCOVERING_CITIES")
            appAlertService.info(
                "ImportPipeline",
                "Starting post-import pipeline for ${batchIds.size} activity(ies): discovering missing cities."
            )
            cityAutoDiscoveryService.discoverAndImportMissingCities()

            lastStage.set("CHECKING_PBF")
            val missingPbf = runCatching {
                geofabrikPbfService.listCountries()
                    .filter { !it.downloaded }
                    .map { it.country }
            }.getOrElse { ex ->
                appAlertService.warn("ImportPipeline", "Could not inspect local PBF files: ${ex.message}")
                emptyList()
            }
            suggestedPbfCountries.set(missingPbf)
            if (missingPbf.isNotEmpty()) {
                appAlertService.info(
                    "GeofabrikPBF",
                    "Local PBF not downloaded yet for: ${missingPbf.joinToString(", ")}. Downloading speeds up future city imports."
                )
            }

            lastStage.set("RECALCULATING_COVERAGE")
            val status = streetCoverageService.getRecalculateStatus()
            if (!status.running) {
                streetCoverageService.startRecalculateAsync(cityId = null, resume = false, onlyMissing = true)
            } else {
                appAlertService.info(
                    "ImportPipeline",
                    "Coverage recalculation already in progress; skipped duplicate trigger."
                )
            }

            lastStage.set("COMPLETED")
            lastRunAt.set(Instant.now().toString())
        } catch (ex: Exception) {
            val msg = ex.message ?: ex.javaClass.simpleName
            lastStage.set("ERROR")
            lastError.set(msg)
            log.error("Post-import pipeline failed: {}", msg, ex)
            appAlertService.error("ImportPipeline", "Pipeline failed: $msg")
        } finally {
            running.set(false)
            val hasMore = synchronized(lock) { pendingIds.isNotEmpty() }
            if (hasMore) {
                synchronized(lock) {
                    scheduledTask?.cancel(false)
                    scheduledTask = scheduler.schedule(
                        { runPipeline() },
                        debounceSeconds.coerceAtLeast(0L),
                        TimeUnit.SECONDS
                    )
                }
            }
        }
    }

    fun getStatus(): ImportPipelineStatusDto = ImportPipelineStatusDto(
        running = running.get(),
        pendingActivitiesCount = synchronized(lock) { pendingIds.size },
        lastStage = lastStage.get(),
        lastRunAt = lastRunAt.get(),
        lastError = lastError.get(),
        suggestedPbfCountries = suggestedPbfCountries.get()
    )
}
