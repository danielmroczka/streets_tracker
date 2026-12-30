package com.streetstracker.admin

import com.fasterxml.jackson.databind.ObjectMapper
import jakarta.annotation.PostConstruct
import org.slf4j.LoggerFactory
import org.springframework.beans.factory.annotation.Value
import org.springframework.stereotype.Service
import java.nio.file.Files
import java.nio.file.Path
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

data class RuntimeConfigDto(
    val recalcBatchSize: Int,
    val recalcWorkers: Int,
    val recalcBufferDeg: Double,
    val recalcDWithinDeg: Double,
    val recalcQuadSegs: Int,
    val activityListDefaultLimit: Int,
    val routeMaxKm: Double = 50.0,
    val routeSegmentLimit: Int = 12000,
    val completeNMaxKm: Double = 150.0,
    val approxBoundaryConcavity: Double = 0.75,
    val batchStreamingImport: Boolean = false,
    val pbfAutoUpdateEnabled: Boolean = true,
    val pbfAutoUpdateStartHour: Int = 1,
    val pbfAutoUpdateEndHour: Int = 5
)

@Service
class RuntimeConfigService(
    private val objectMapper: ObjectMapper,
    @param:Value("\${streets-tracker.runtime-config.path:./data/runtime_config.json}")
    private val configPathStr: String
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val recalcBatchSize = AtomicInteger(50)
    private val recalcWorkers = AtomicInteger(2)
    private val recalcBufferDeg = AtomicReference(0.00028)
    private val recalcDWithinDeg = AtomicReference(0.0003)
    private val recalcQuadSegs = AtomicInteger(2)
    private val activityListDefaultLimit = AtomicInteger(50)
    private val routeMaxKm = AtomicReference(50.0)
    private val routeSegmentLimit = AtomicInteger(12000)
    private val completeNMaxKm = AtomicReference(150.0)
    private val approxBoundaryConcavity = AtomicReference(0.75)
    private val batchStreamingImport = AtomicBoolean(false)
    private val pbfAutoUpdateEnabled = AtomicBoolean(true)
    private val pbfAutoUpdateStartHour = AtomicInteger(1)
    private val pbfAutoUpdateEndHour = AtomicInteger(5)

    @PostConstruct
    fun loadFromDisk() {
        val path = Path.of(configPathStr)
        if (!Files.isRegularFile(path)) return
        runCatching {
            val saved = objectMapper.readValue(Files.readString(path), RuntimeConfigDto::class.java)
            applyValues(saved)
            log.info("Loaded persisted runtime config from {}", path.toAbsolutePath())
        }.onFailure { ex ->
            log.warn("Failed to load runtime config from {}: {}", path, ex.message)
        }
    }

    private fun applyValues(update: RuntimeConfigDto) {
        recalcBatchSize.set(update.recalcBatchSize.coerceIn(10, 1000))
        recalcWorkers.set(update.recalcWorkers.coerceIn(1, 8))
        recalcBufferDeg.set(update.recalcBufferDeg.coerceIn(0.00005, 0.002))
        recalcDWithinDeg.set(update.recalcDWithinDeg.coerceIn(0.00005, 0.002))
        recalcQuadSegs.set(update.recalcQuadSegs.coerceIn(1, 8))
        activityListDefaultLimit.set(update.activityListDefaultLimit.coerceIn(20, 1000))
        routeMaxKm.set(update.routeMaxKm.coerceIn(5.0, 200.0))
        routeSegmentLimit.set(update.routeSegmentLimit.coerceIn(2000, 50000))
        completeNMaxKm.set(update.completeNMaxKm.coerceIn(10.0, 500.0))
        approxBoundaryConcavity.set(update.approxBoundaryConcavity.coerceIn(0.5, 1.0))
        batchStreamingImport.set(update.batchStreamingImport)
        pbfAutoUpdateEnabled.set(update.pbfAutoUpdateEnabled)
        pbfAutoUpdateStartHour.set(update.pbfAutoUpdateStartHour.coerceIn(0, 23))
        pbfAutoUpdateEndHour.set(update.pbfAutoUpdateEndHour.coerceIn(0, 23))
    }

    fun getConfig(): RuntimeConfigDto = RuntimeConfigDto(
        recalcBatchSize = recalcBatchSize.get(),
        recalcWorkers = recalcWorkers.get(),
        recalcBufferDeg = recalcBufferDeg.get(),
        recalcDWithinDeg = recalcDWithinDeg.get(),
        recalcQuadSegs = recalcQuadSegs.get(),
        activityListDefaultLimit = activityListDefaultLimit.get(),
        routeMaxKm = routeMaxKm.get(),
        routeSegmentLimit = routeSegmentLimit.get(),
        completeNMaxKm = completeNMaxKm.get(),
        approxBoundaryConcavity = approxBoundaryConcavity.get(),
        batchStreamingImport = batchStreamingImport.get(),
        pbfAutoUpdateEnabled = pbfAutoUpdateEnabled.get(),
        pbfAutoUpdateStartHour = pbfAutoUpdateStartHour.get(),
        pbfAutoUpdateEndHour = pbfAutoUpdateEndHour.get()
    )

    fun updateConfig(update: RuntimeConfigDto): RuntimeConfigDto {
        val previous = getConfig()
        applyValues(update)
        val current = getConfig()
        log.info("Runtime config updated: {} -> {}", previous, current)
        runCatching {
            val path = Path.of(configPathStr)
            path.parent?.let { Files.createDirectories(it) }
            Files.writeString(path, objectMapper.writerWithDefaultPrettyPrinter().writeValueAsString(current))
        }.onFailure { ex ->
            log.warn("Failed to persist runtime config to {}: {}", configPathStr, ex.message)
        }
        return current
    }

    fun getRecalcBatchSize(): Int = recalcBatchSize.get()
    fun getRecalcWorkers(): Int = recalcWorkers.get()
    fun getRecalcBufferDeg(): Double = recalcBufferDeg.get()
    fun getRecalcDWithinDeg(): Double = recalcDWithinDeg.get()
    fun getRecalcQuadSegs(): Int = recalcQuadSegs.get()
    fun getActivityListDefaultLimit(): Int = activityListDefaultLimit.get()
    fun getRouteMaxKm(): Double = routeMaxKm.get()
    fun getRouteSegmentLimit(): Int = routeSegmentLimit.get()
    fun getCompleteNMaxKm(): Double = completeNMaxKm.get()
    fun getApproxBoundaryConcavity(): Double = approxBoundaryConcavity.get()
    fun isBatchStreamingImport(): Boolean = batchStreamingImport.get()
    fun isPbfAutoUpdateEnabled(): Boolean = pbfAutoUpdateEnabled.get()
    fun getPbfAutoUpdateStartHour(): Int = pbfAutoUpdateStartHour.get()
    fun getPbfAutoUpdateEndHour(): Int = pbfAutoUpdateEndHour.get()
}
