package com.streetstracker.admin

import org.springframework.stereotype.Service
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

data class RuntimeConfigDto(
    val recalcBatchSize: Int,
    val recalcWorkers: Int,
    val recalcBufferDeg: Double,
    val recalcDWithinDeg: Double,
    val recalcQuadSegs: Int,
    val activityListDefaultLimit: Int
)

@Service
class RuntimeConfigService {
    private val recalcBatchSize = AtomicInteger(50)
    private val recalcWorkers = AtomicInteger(2)
    private val recalcBufferDeg = AtomicReference(0.00028)
    private val recalcDWithinDeg = AtomicReference(0.0003)
    private val recalcQuadSegs = AtomicInteger(2)
    private val activityListDefaultLimit = AtomicInteger(200)

    fun getConfig(): RuntimeConfigDto = RuntimeConfigDto(
        recalcBatchSize = recalcBatchSize.get(),
        recalcWorkers = recalcWorkers.get(),
        recalcBufferDeg = recalcBufferDeg.get(),
        recalcDWithinDeg = recalcDWithinDeg.get(),
        recalcQuadSegs = recalcQuadSegs.get(),
        activityListDefaultLimit = activityListDefaultLimit.get()
    )

    fun updateConfig(update: RuntimeConfigDto): RuntimeConfigDto {
        recalcBatchSize.set(update.recalcBatchSize.coerceIn(10, 1000))
        recalcWorkers.set(update.recalcWorkers.coerceIn(1, 8))
        recalcBufferDeg.set(update.recalcBufferDeg.coerceIn(0.00005, 0.002))
        recalcDWithinDeg.set(update.recalcDWithinDeg.coerceIn(0.00005, 0.002))
        recalcQuadSegs.set(update.recalcQuadSegs.coerceIn(1, 8))
        activityListDefaultLimit.set(update.activityListDefaultLimit.coerceIn(20, 1000))
        return getConfig()
    }

    fun getRecalcBatchSize(): Int = recalcBatchSize.get()
    fun getRecalcWorkers(): Int = recalcWorkers.get()
    fun getRecalcBufferDeg(): Double = recalcBufferDeg.get()
    fun getRecalcDWithinDeg(): Double = recalcDWithinDeg.get()
    fun getRecalcQuadSegs(): Int = recalcQuadSegs.get()
    fun getActivityListDefaultLimit(): Int = activityListDefaultLimit.get()
}
