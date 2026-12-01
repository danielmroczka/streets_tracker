package com.streetstracker.api

import org.springframework.stereotype.Controller
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.RequestMapping
import org.springframework.web.bind.annotation.ResponseBody

@Controller
class HealthController {

    @GetMapping("/")
    fun root(): String = "redirect:/swagger-ui.html"

    @GetMapping("/api/v1/health")
    @ResponseBody
    fun health(): Map<String, String> = mapOf(
        "status" to "UP",
        "service" to "streets-tracker-backend"
    )
}
