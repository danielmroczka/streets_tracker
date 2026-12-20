package com.streetstracker.gpx

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import java.time.Instant
import java.time.ZoneOffset

class ActivityNameGeneratorTest {

    @Test
    fun `keeps custom user name untouched`() {
        val ts = Instant.parse("2026-05-01T08:00:00Z")
        assertEquals(
            "Loop around Kraków",
            ActivityNameGenerator.suggestName("Loop around Kraków", "walking", ts, ZoneOffset.UTC)
        )
    }

    @Test
    fun `generates Strava-style names for generic TCX and FIT names`() {
        assertEquals(
            "Morning Walk",
            ActivityNameGenerator.suggestName("TCX Walking", "walking", Instant.parse("2026-05-01T08:00:00Z"), ZoneOffset.UTC)
        )
        assertEquals(
            "Afternoon Hike",
            ActivityNameGenerator.suggestName("FIT Activity", "hiking", Instant.parse("2026-05-01T14:00:00Z"), ZoneOffset.UTC)
        )
        assertEquals(
            "Evening Run",
            ActivityNameGenerator.suggestName(null, "running", Instant.parse("2026-05-01T18:30:00Z"), ZoneOffset.UTC)
        )
        assertEquals(
            "Night Walk",
            ActivityNameGenerator.suggestName("TCX Walk", "walk", Instant.parse("2026-05-01T23:15:00Z"), ZoneOffset.UTC)
        )
    }
}
