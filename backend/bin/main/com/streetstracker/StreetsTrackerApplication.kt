package com.streetstracker

import org.springframework.boot.autoconfigure.SpringBootApplication
import org.springframework.boot.runApplication
import org.springframework.scheduling.annotation.EnableScheduling

@SpringBootApplication
@EnableScheduling
class StreetsTrackerApplication

fun main(args: Array<String>) {
    runApplication<StreetsTrackerApplication>(*args)
}
