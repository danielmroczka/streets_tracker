package com.streetstracker.api

import com.streetstracker.routing.OptimalRouteDto
import com.streetstracker.routing.RouteOptimizerService
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RequestParam
import org.springframework.web.bind.annotation.RestController

@RestController
@RequestMapping("/api/v1/routes")
class RouteController(
    private val routeOptimizerService: RouteOptimizerService
) {

    @GetMapping("/optimize")
    fun optimizeRoute(
        @RequestParam startLat: Double,
        @RequestParam startLon: Double,
        @RequestParam(defaultValue = "5.0") targetKm: Double,
        @RequestParam(required = false) endLat: Double?,
        @RequestParam(required = false) endLon: Double?
    ): OptimalRouteDto =
        routeOptimizerService.optimizeRoute(
            startLat = startLat,
            startLon = startLon,
            targetKm = targetKm,
            endLat = endLat,
            endLon = endLon
        )
}
