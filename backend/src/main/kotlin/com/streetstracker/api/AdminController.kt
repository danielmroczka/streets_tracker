package com.streetstracker.api

import com.streetstracker.admin.RuntimeConfigDto
import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.coverage.RecalculateStatusDto
import com.streetstracker.coverage.StreetCoverageService
import com.streetstracker.osm.CityAutoDiscoveryService
import com.streetstracker.osm.CityDiscoveryStatusDto
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.PutMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RestController

data class AdminTasksDto(
    val recalculation: RecalculateStatusDto,
    val recalculationPaused: Boolean,
    val cityDiscovery: CityDiscoveryStatusDto
)

@RestController
@RequestMapping("/api/v1/admin")
class AdminController(
    private val runtimeConfigService: RuntimeConfigService,
    private val streetCoverageService: StreetCoverageService,
    private val cityAutoDiscoveryService: CityAutoDiscoveryService
) {

    @GetMapping("/config")
    fun getConfig(): RuntimeConfigDto = runtimeConfigService.getConfig()

    @PutMapping("/config")
    fun updateConfig(@RequestBody config: RuntimeConfigDto): RuntimeConfigDto =
        runtimeConfigService.updateConfig(config)

    @GetMapping("/tasks")
    fun getTasks(): AdminTasksDto = AdminTasksDto(
        recalculation = streetCoverageService.getRecalculateStatus(),
        recalculationPaused = streetCoverageService.isRecalculatePaused(),
        cityDiscovery = cityAutoDiscoveryService.getStatus()
    )

    @PostMapping("/tasks/recalculate/pause")
    fun pauseRecalculate(): RecalculateStatusDto =
        streetCoverageService.pauseRecalculate()

    @PostMapping("/tasks/recalculate/resume")
    fun resumeRecalculate(): RecalculateStatusDto =
        streetCoverageService.resumeRecalculate()

    @PostMapping("/tasks/recalculate/stop")
    fun stopRecalculate(): RecalculateStatusDto =
        streetCoverageService.stopRecalculate()
}
