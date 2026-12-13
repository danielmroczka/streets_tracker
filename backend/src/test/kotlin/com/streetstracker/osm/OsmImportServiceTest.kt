package com.streetstracker.osm

import com.fasterxml.jackson.databind.ObjectMapper
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.mockito.Mockito.mock
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import org.springframework.jdbc.core.JdbcTemplate

class OsmImportServiceTest {

    @Test
    fun `getMirrorHealth lists configured Overpass endpoints`() {
        val service = OsmImportService(
            mock(JdbcTemplate::class.java),
            ObjectMapper(),
            mock(GeofabrikPbfService::class.java)
        )

        val mirrors = service.getMirrorHealth()
        assertTrue(mirrors.size >= 5)
        assertTrue(mirrors.any { it.url.contains("overpass-api.de") })
        assertTrue(mirrors.any { it.url.contains("overpass.osm.ch") })
    }

    @Test
    fun `importCityStreets prefers local Geofabrik PBF when available`() {
        val jdbc = mock(JdbcTemplate::class.java)
        val pbf = mock(GeofabrikPbfService::class.java)
        val expected = OsmImportSummary(cityId = 42L, cityName = "Warsaw", streetsImported = 120, segmentsImported = 340)
        `when`(pbf.importCityFromPbf("Warsaw", "Poland")).thenReturn(expected)

        val service = OsmImportService(jdbc, ObjectMapper(), pbf)
        val result = service.importCityStreets("Warsaw", "Poland")

        assertEquals(expected, result)
        verify(pbf).importCityFromPbf("Warsaw", "Poland")
    }
}
