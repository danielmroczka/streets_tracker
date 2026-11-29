package com.streetstracker.api

import com.streetstracker.gpx.GpxImportService
import com.streetstracker.gpx.ImportSummary
import jakarta.validation.Valid
import jakarta.validation.constraints.NotBlank
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.RestController
import java.nio.file.Path

data class GpxImportRequest(
    @field:NotBlank
    val directoryPath: String
)

@RestController
@RequestMapping("/api/v1/import")
class ImportController(
    private val gpxImportService: GpxImportService
) {

    @PostMapping("/gpx")
    fun importGpxDirectory(@Valid @RequestBody request: GpxImportRequest): ImportSummary =
        gpxImportService.importDirectory(Path.of(request.directoryPath))
}
