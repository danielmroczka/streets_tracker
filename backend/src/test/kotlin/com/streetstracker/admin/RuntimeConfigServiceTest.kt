package com.streetstracker.admin

import com.fasterxml.jackson.databind.ObjectMapper
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.nio.file.Path

class RuntimeConfigServiceTest {

    @TempDir
    lateinit var tempDir: Path

    @Test
    fun `updateConfig clamps bounds, persists to disk, and reloads on next startup`() {
        val configFile = tempDir.resolve("runtime_config.json").toString()
        val mapper = ObjectMapper().findAndRegisterModules()

        val firstInstance = RuntimeConfigService(mapper, configFile)
        val saved = firstInstance.updateConfig(
            RuntimeConfigDto(
                recalcBatchSize = 5000, // clamped to 1000
                recalcWorkers = 12,     // clamped to 8
                recalcBufferDeg = 0.0005,
                recalcDWithinDeg = 0.0004,
                recalcQuadSegs = 4,
                activityListDefaultLimit = 350
            )
        )

        assertEquals(1000, saved.recalcBatchSize)
        assertEquals(8, saved.recalcWorkers)
        assertEquals(0.0005, saved.recalcBufferDeg)
        assertEquals(350, saved.activityListDefaultLimit)

        // Simulate server restart by creating a new instance and loading from disk
        val restartedInstance = RuntimeConfigService(mapper, configFile)
        restartedInstance.loadFromDisk()
        val reloaded = restartedInstance.getConfig()

        assertEquals(saved, reloaded)
    }
}
