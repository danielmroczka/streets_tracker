package com.streetstracker.api

import com.streetstracker.osm.OsmImportService
import com.streetstracker.osm.OsmImportSummary
import jakarta.validation.Valid
import jakarta.validation.constraints.NotBlank
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RestController

data class OsmImportRequest(
    @field:NotBlank
    val cityName: String,
    val country: String? = null
)

@RestController
@RequestMapping("/api/v1/osm")
class OsmController(
    private val osmImportService: OsmImportService
) {

    @PostMapping("/import")
    fun importCity(@Valid @RequestBody request: OsmImportRequest): OsmImportSummary =
        osmImportService.importCityStreets(request.cityName, request.country)
}
