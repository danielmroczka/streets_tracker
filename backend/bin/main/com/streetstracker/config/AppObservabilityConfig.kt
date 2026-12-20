package com.streetstracker.config

import org.springframework.boot.actuate.health.Health
import org.springframework.boot.actuate.health.HealthIndicator
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Component

@Component("databaseStats")
class DatabaseStatsHealthIndicator(
    private val jdbcTemplate: JdbcTemplate
) : HealthIndicator {

    override fun health(): Health = try {
        val activities = jdbcTemplate.queryForObject("SELECT COUNT(*) FROM activities", Long::class.java) ?: 0L
        val cities = jdbcTemplate.queryForObject("SELECT COUNT(*) FROM cities", Long::class.java) ?: 0L
        val segments = jdbcTemplate.queryForObject("SELECT COUNT(*) FROM street_segments", Long::class.java) ?: 0L
        Health.up()
            .withDetail("activities", activities)
            .withDetail("cities", cities)
            .withDetail("streetSegments", segments)
            .build()
    } catch (ex: Exception) {
        Health.down(ex).build()
    }
}
