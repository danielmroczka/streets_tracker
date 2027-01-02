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

    private val highSpeedArterials = setOf(
        "primary",
        "primary_link",
        "secondary",
        "secondary_link"
    )

    private val noSidewalkValues = setOf("no", "none")

    private val nonStreetHighways = setOf(
        "construction",
        "proposed",
        "raceway",
        "escape",
        "bus_guideway",
        "busway",
        "platform",
        "corridor",
        "elevator",
        "via_ferrata",
        "ferry"
    )

    private val excludedServiceTypes = setOf(
        "parking_aisle",
        "driveway",
        "drive-through",
        "alley",
        "emergency_access",
        "yard",
        "loading_dock",
        "bus",
        "rail"
    )

    private val deniedAccess = setOf(
        "private",
        "no",
        "customers",
        "delivery",
        "restricted",
        "military",
        "permit",
        "discouraged",
        "agricultural",
        "forestry",
        "employees",
        "destination"
    )
    private val allowedFootOverrides = setOf("yes", "designated", "permissive")
    private val sidewalkValues = setOf("both", "left", "right", "yes", "separate")

    fun isWalkableAndPublic(tags: Map<String, String>): Boolean {
        val highway = tags["highway"]?.trim()?.lowercase() ?: return false
        val foot = tags["foot"]?.trim()?.lowercase()
        val access = tags["access"]?.trim()?.lowercase()
        val sidewalk = tags["sidewalk"]?.trim()?.lowercase()
        val service = tags["service"]?.trim()?.lowercase()
        val motorroad = tags["motorroad"]?.trim()?.lowercase()
        val expressway = tags["expressway"]?.trim()?.lowercase()
        val area = tags["area"]?.trim()?.lowercase()
        val indoor = tags["indoor"]?.trim()?.lowercase()
        val tunnel = tags["tunnel"]?.trim()?.lowercase()

        if (highway in nonStreetHighways) return false
        if (area == "yes") return false
        if (tunnel == "building_passage") return false
        if (foot in deniedAccess) return false

        val hasExplicitFoot = foot in allowedFootOverrides
        val hasSidewalk = sidewalk in sidewalkValues

        if (indoor == "yes" && !hasExplicitFoot) return false
        if (tunnel == "yes" && !hasExplicitFoot && !hasSidewalk) return false
        if ((motorroad == "yes" || expressway == "yes") && !hasExplicitFoot && !hasSidewalk) return false
        if (highway == "cycleway" && !hasExplicitFoot) return false
        if (highway in motorwaysAndTrunks && !hasExplicitFoot && !hasSidewalk) return false
        if (highway in highSpeedArterials && sidewalk in noSidewalkValues && !hasExplicitFoot) return false
        if (highway == "service" && service in excludedServiceTypes && !hasExplicitFoot) return false
        if (access in deniedAccess && !hasExplicitFoot) return false

        return true
    }
}
