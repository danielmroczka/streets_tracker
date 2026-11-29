package com.streetstracker

import org.springframework.boot.autoconfigure.SpringBootApplication
import org.springframework.boot.runApplication

@SpringBootApplication
class StreetsTrackerApplication

fun main(args: Array<String>) {
    runApplication<StreetsTrackerApplication>(*args)
}
