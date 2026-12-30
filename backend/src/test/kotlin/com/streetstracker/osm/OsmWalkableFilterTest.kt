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
}
