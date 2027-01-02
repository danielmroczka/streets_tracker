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

    /**
     * Returns true when an OSM closed way represents a private/semi-private area whose
     * interior paths should be excluded from public street completion (e.g. allotment gardens, malls).
     */
    fun isExcludedAreaPolygon(tags: Map<String, String>): Boolean {
        val landuse = tags["landuse"]?.trim()?.lowercase()
        val shop = tags["shop"]?.trim()?.lowercase()
        return landuse == "allotments" || shop == "mall"
    }

    /**
     * Ray-casting point-in-polygon test for (lat, lon) pairs.
     */
    fun isPointInPolygon(lat: Double, lon: Double, polygon: List<Pair<Double, Double>>): Boolean {
        if (polygon.size < 3) return false
        var inside = false
        var j = polygon.lastIndex
        for (i in polygon.indices) {
            val yi = polygon[i].first
            val xi = polygon[i].second
            val yj = polygon[j].first
            val xj = polygon[j].second
            val intersects = ((yi > lat) != (yj > lat)) &&
                (lon < (xj - xi) * (lat - yi) / (yj - yi) + xi)
            if (intersects) inside = !inside
            j = i
        }
        return inside
    }

    /**
     * Returns true if the midpoint of [coords] falls inside any polygon in [excludedPolygons].
     */
    fun isWayInsideExcludedArea(
        coords: List<Pair<Double, Double>>,
        excludedPolygons: List<List<Pair<Double, Double>>>
    ): Boolean {
        if (coords.isEmpty() || excludedPolygons.isEmpty()) return false
        val mid = coords[coords.size / 2]
        return excludedPolygons.any { polygon -> isPointInPolygon(mid.first, mid.second, polygon) }
    }
}
