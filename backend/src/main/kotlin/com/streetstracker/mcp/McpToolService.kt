package com.streetstracker.mcp

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.coverage.StreetCoverageService
import com.streetstracker.gpx.ActivityService
import com.streetstracker.gpx.BatchUploadWatcherService
import org.springframework.stereotype.Service

data class McpToolDefinition(
    val name: String,
    val description: String,
    val inputSchema: Map<String, Any>
)

sealed interface McpToolResult {
    data class Success(val text: String) : McpToolResult
    data class Error(val message: String) : McpToolResult
}

@Service
class McpToolService(
    private val streetCoverageService: StreetCoverageService,
    private val activityService: ActivityService,
    private val batchUploadWatcherService: BatchUploadWatcherService,
    private val objectMapper: ObjectMapper
) {

    fun listTools(): List<McpToolDefinition> = listOf(
        McpToolDefinition(
            name = "get_city_coverage",
            description = "Returns street coverage summaries for all tracked cities.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to emptyMap<String, Any>()
            )
        ),
        McpToolDefinition(
            name = "count_activities",
            description = "Returns the exact total number of imported activities in one call. Always use this tool when asked how many activities exist (do NOT paginate list_recent_activities).",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to emptyMap<String, Any>()
            )
        ),
        McpToolDefinition(
            name = "list_recent_activities",
            description = "Lists recently imported activities with optional pagination and date filters. For counting total activities, use count_activities instead of paginating.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to mapOf(
                    "limit" to mapOf("type" to "integer", "description" to "Max items to return (1-100, default 20)."),
                    "offset" to mapOf("type" to "integer", "description" to "Pagination offset (default 0)."),
                    "from" to mapOf("type" to "string", "description" to "Optional start date filter (ISO-8601)."),
                    "to" to mapOf("type" to "string", "description" to "Optional end date filter (ISO-8601).")
                )
            )
        ),
        McpToolDefinition(
            name = "get_activity_streets",
            description = "Returns completed and partially covered streets for a specific activity ID.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to mapOf(
                    "activityId" to mapOf("type" to "integer", "description" to "The activity ID.")
                ),
                "required" to listOf("activityId")
            )
        ),
        McpToolDefinition(
            name = "get_nearby_streets",
            description = "Returns street coverage around the given latitude and longitude within radiusMeters.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to mapOf(
                    "lat" to mapOf("type" to "number", "description" to "Latitude in WGS84 degrees."),
                    "lon" to mapOf("type" to "number", "description" to "Longitude in WGS84 degrees."),
                    "radiusMeters" to mapOf("type" to "number", "description" to "Search radius in meters (default 300).")
                ),
                "required" to listOf("lat", "lon")
            )
        ),
        McpToolDefinition(
            name = "get_batch_upload_status",
            description = "Returns the current status of the batch upload watcher queue and recent errors.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to emptyMap<String, Any>()
            )
        )
    )

    fun callTool(name: String, arguments: Map<String, Any?>): McpToolResult = when (name) {
        "get_city_coverage" -> toJsonResult(streetCoverageService.getCityCoverageSummaries())
        "count_activities" -> toJsonResult(mapOf("count" to activityService.countActivities()))
        "list_recent_activities" -> {
            val limit = ((arguments["limit"] as? Number)?.toInt() ?: 20).coerceIn(1, 100)
            val offset = ((arguments["offset"] as? Number)?.toInt() ?: 0).coerceAtLeast(0)
            val from = arguments["from"] as? String
            val to = arguments["to"] as? String
            toJsonResult(activityService.listActivities(limit = limit, offset = offset, from = from, to = to))
        }
        "get_activity_streets" -> {
            val activityId = (arguments["activityId"] as? Number)?.toLong()
                ?: return McpToolResult.Error("Missing or invalid required parameter: activityId")
            toJsonResult(activityService.getActivityStreets(activityId))
        }
        "get_nearby_streets" -> {
            val lat = (arguments["lat"] as? Number)?.toDouble()
                ?: return McpToolResult.Error("Missing or invalid required parameter: lat")
            val lon = (arguments["lon"] as? Number)?.toDouble()
                ?: return McpToolResult.Error("Missing or invalid required parameter: lon")
            val radius = ((arguments["radiusMeters"] as? Number)?.toDouble() ?: 300.0).coerceIn(10.0, 5000.0)
            toJsonResult(streetCoverageService.getNearbyStreets(lat, lon, radius))
        }
        "get_batch_upload_status" -> toJsonResult(batchUploadWatcherService.getStatus())
        else -> McpToolResult.Error("Unknown tool: $name")
    }

    private fun toJsonResult(payload: Any): McpToolResult =
        McpToolResult.Success(objectMapper.writeValueAsString(payload))
}
