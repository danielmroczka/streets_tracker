package com.streetstracker.gpx

object ActivityTypeFilter {
    private val allowedTypes = setOf(
        "walk",
        "walking",
        "run",
        "running",
        "hike",
        "hiking",
        "trail_run",
        "trail run",
        "trailrun",
        "virtualrun"
    )

    fun isAllowed(activityType: String?): Boolean {
        val normalized = activityType?.trim()?.lowercase() ?: return false
        return normalized in allowedTypes
    }
}
