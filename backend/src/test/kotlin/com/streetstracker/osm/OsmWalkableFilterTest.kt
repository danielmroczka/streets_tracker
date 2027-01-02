package com.streetstracker.osm

import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class OsmWalkableFilterTest {

    @Test
    fun `excludes motorways and trunks without explicit foot access`() {
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "motorway")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "trunk_link")))
        assertTrue(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "trunk", "sidewalk" to "both")))
        assertTrue(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "trunk", "foot" to "yes")))
    }

    @Test
    fun `excludes private and no-access ways unless explicitly foot-allowed`() {
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "residential", "access" to "private")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "service", "foot" to "no")))
        assertTrue(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "service", "access" to "private", "foot" to "permissive")))
        assertTrue(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "residential")))
    }

    @Test
    fun `excludes CityStrides-ineligible service roads, restricted access, and non-street highways`() {
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "service", "service" to "parking_aisle")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "service", "service" to "driveway")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "service", "service" to "alley")))
        assertTrue(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "service", "service" to "alley", "foot" to "yes")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "residential", "access" to "customers")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "residential", "access" to "delivery")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "construction")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "proposed")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "primary", "sidewalk" to "no")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "secondary", "sidewalk" to "none")))
        assertTrue(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "primary", "sidewalk" to "no", "foot" to "yes")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "primary", "motorroad" to "yes")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "busway")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "cycleway")))
        assertTrue(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "cycleway", "foot" to "designated")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "residential", "access" to "military")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "footway", "indoor" to "yes")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "footway", "tunnel" to "building_passage")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "primary", "tunnel" to "yes")))
        assertTrue(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "footway", "tunnel" to "yes", "foot" to "yes")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "service", "service" to "yard")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "residential", "access" to "agricultural")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "primary", "expressway" to "yes")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "pedestrian", "area" to "yes")))
        assertFalse(OsmWalkableFilter.isWalkableAndPublic(mapOf("highway" to "via_ferrata")))
    }

    @Test
    fun `detects excluded area polygons for allotments and malls`() {
        assertTrue(OsmWalkableFilter.isExcludedAreaPolygon(mapOf("landuse" to "allotments")))
        assertTrue(OsmWalkableFilter.isExcludedAreaPolygon(mapOf("shop" to "mall")))
        assertFalse(OsmWalkableFilter.isExcludedAreaPolygon(mapOf("landuse" to "residential")))
        assertFalse(OsmWalkableFilter.isExcludedAreaPolygon(mapOf("highway" to "footway")))
    }

    @Test
    fun `excludes ways whose midpoint lies inside an excluded polygon`() {
        val square = listOf(
            48.20 to 16.40,
            48.20 to 16.41,
            48.21 to 16.41,
            48.21 to 16.40
        )
        val insideWay = listOf(48.202 to 16.402, 48.205 to 16.405, 48.208 to 16.408)
        val outsideWay = listOf(48.22 to 16.42, 48.225 to 16.425, 48.23 to 16.43)

        assertTrue(OsmWalkableFilter.isPointInPolygon(48.205, 16.405, square))
        assertFalse(OsmWalkableFilter.isPointInPolygon(48.22, 16.42, square))
        assertTrue(OsmWalkableFilter.isWayInsideExcludedArea(insideWay, listOf(square)))
        assertFalse(OsmWalkableFilter.isWayInsideExcludedArea(outsideWay, listOf(square)))
    }
}
