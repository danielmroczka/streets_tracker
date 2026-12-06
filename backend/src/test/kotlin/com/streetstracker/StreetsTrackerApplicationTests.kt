package com.streetstracker

import org.junit.jupiter.api.Test
import org.springframework.boot.autoconfigure.EnableAutoConfiguration
import org.springframework.boot.autoconfigure.flyway.FlywayAutoConfiguration
import org.springframework.boot.autoconfigure.jdbc.DataSourceAutoConfiguration
import org.springframework.boot.test.context.SpringBootTest
import org.springframework.context.annotation.Bean
import org.springframework.context.annotation.Configuration
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.jdbc.datasource.DriverManagerDataSource
import org.springframework.test.context.ContextConfiguration

@SpringBootTest(
    classes = [
        StreetsTrackerApplication::class,
        StreetsTrackerApplicationTests.TestDatabaseConfig::class
    ],
    properties = [
        "streets-tracker.batch-upload.enabled=false"
    ]
)
@EnableAutoConfiguration(
    exclude = [
        DataSourceAutoConfiguration::class,
        FlywayAutoConfiguration::class
    ]
)
@ContextConfiguration
class StreetsTrackerApplicationTests {

    @Configuration
    class TestDatabaseConfig {
        @Bean
        fun jdbcTemplate(): JdbcTemplate = JdbcTemplate(DriverManagerDataSource())
    }

    @Test
    fun contextLoads() {
        // Verifies that the Spring Boot application context starts and all beans wire cleanly.
    }
}
