package com.streetstracker.osm

/**
 * Pure domain filter determining whether an OSM way is walkable and publicly accessible.
 * Excludes ring roads/motorways and private/no-access ways unless explicitly marked foot-accessible.
 */
object OsmWalkableFilter {
    private val motorwaysAndTrunks = setOf(
        "motorway",
        "motorway_link",
        "trunk",
        "trunk_link"
    )

    private val deniedAccess = setOf("private", "no")
    private val allowedFootOverrides = setOf("yes", "designated", "permissive")
    private val sidewalkValues = setOf("both", "left", "right", "yes", "separate")

    fun isWalkableAndPublic(tags: Map<String, String>): Boolean {
        val highway = tags["highway"]?.trim()?.lowercase() ?: return false
        val foot = tags["foot"]?.trim()?.lowercase()
        val access = tags["access"]?.trim()?.lowercase()
        val sidewalk = tags["sidewalk"]?.trim()?.lowercase()

        if (foot in deniedAccess) return false

        val hasExplicitFoot = foot in allowedFootOverrides
        val hasSidewalk = sidewalk in sidewalkValues

        if (highway in motorwaysAndTrunks && !hasExplicitFoot && !hasSidewalk) return false
        if (access in deniedAccess && !hasExplicitFoot) return false

        return true
    }
}
