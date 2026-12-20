package com.streetstracker.gpx

import java.time.Instant
import java.time.ZoneId

object ActivityNameGenerator {
    private val genericPatterns = listOf(
        Regex("^tcx\\b.*", RegexOption.IGNORE_CASE),
        Regex("^fit\\s+activity$", RegexOption.IGNORE_CASE),
        Regex("^gpx\\s+activity$", RegexOption.IGNORE_CASE),
        Regex("^activity\\s*#?\\d*$", RegexOption.IGNORE_CASE),
        Regex("^untitled$", RegexOption.IGNORE_CASE)
    )

    fun isGenericName(rawName: String?): Boolean {
        val trimmed = rawName?.trim()
        if (trimmed.isNullOrEmpty()) return true
        return genericPatterns.any { it.matches(trimmed) }
    }

    fun suggestName(
        rawName: String?,
        activityType: String?,
        startedAt: Instant?,
        zoneId: ZoneId = ZoneId.systemDefault()
    ): String? {
        if (!isGenericName(rawName)) return rawName?.trim()
        if (startedAt == null) return rawName?.trim()?.takeIf { it.isNotEmpty() }

        val hour = startedAt.atZone(zoneId).hour
        val timeOfDay = when (hour) {
            in 5..11 -> "Morning"
            in 12..16 -> "Afternoon"
            in 17..20 -> "Evening"
            else -> "Night"
        }
        val normalizedType = activityType?.trim()?.lowercase() ?: ""
        val typeLabel = when {
            normalizedType.contains("hik") -> "Hike"
            normalizedType.contains("trail") -> "Trail Run"
            normalizedType.contains("run") -> "Run"
            else -> "Walk"
        }
        return "$timeOfDay $typeLabel"
    }
}
