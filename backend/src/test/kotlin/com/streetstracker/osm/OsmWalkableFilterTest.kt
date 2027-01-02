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
}
