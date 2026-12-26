package com.streetstracker.mcp

import com.fasterxml.jackson.databind.ObjectMapper
import com.streetstracker.admin.AppAlertService
import com.streetstracker.admin.ImportPipelineService
import com.streetstracker.auth.AuthService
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
    private val appAlertService: AppAlertService,
    private val importPipelineService: ImportPipelineService,
    private val authService: AuthService,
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
            description = "Returns completed and partially covered streets for a specific activity ID (capped to limit to keep responses compact).",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to mapOf(
                    "activityId" to mapOf("type" to "integer", "description" to "The activity ID."),
                    "limit" to mapOf("type" to "integer", "description" to "Max streets to return (1-200, default 50).")
                ),
                "required" to listOf("activityId")
            )
        ),
        McpToolDefinition(
            name = "get_nearby_streets",
            description = "Returns street coverage around the given latitude and longitude within radiusMeters (capped to limit to keep responses compact).",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to mapOf(
                    "lat" to mapOf("type" to "number", "description" to "Latitude in WGS84 degrees."),
                    "lon" to mapOf("type" to "number", "description" to "Longitude in WGS84 degrees."),
                    "radiusMeters" to mapOf("type" to "number", "description" to "Search radius in meters (10-2000, default 300)."),
                    "limit" to mapOf("type" to "integer", "description" to "Max streets to return (1-200, default 50).")
                ),
                "required" to listOf("lat", "lon")
            )
        ),
        McpToolDefinition(
            name = "get_city_yearly_stats",
            description = "Returns per-year activity count and total distance (km) for a city. Provide cityId or cityName, and optionally year (e.g. 2026). Note: street completion is stored cumulatively, so this reports activity volume per year.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to mapOf(
                    "cityId" to mapOf("type" to "integer", "description" to "Optional city ID."),
                    "cityName" to mapOf("type" to "string", "description" to "Optional city name (case-insensitive match)."),
                    "year" to mapOf("type" to "integer", "description" to "Optional year filter (e.g. 2026).")
                )
            )
        ),
        McpToolDefinition(
            name = "get_almost_finished_streets",
            description = "Returns streets that are nearly completed so you can prioritize finishing them (capped to limit).",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to mapOf(
                    "limit" to mapOf("type" to "integer", "description" to "Max streets to return (1-100, default 30).")
                )
            )
        ),
        McpToolDefinition(
            name = "get_current_street",
            description = "Returns the closest street and its coverage status at the given WGS84 coordinates.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to mapOf(
                    "lat" to mapOf("type" to "number", "description" to "Latitude in WGS84 degrees."),
                    "lon" to mapOf("type" to "number", "description" to "Longitude in WGS84 degrees.")
                ),
                "required" to listOf("lat", "lon")
            )
        ),
        McpToolDefinition(
            name = "geocode_address",
            description = "Geocodes an address or place name into latitude/longitude coordinates. Useful before calling get_nearby_streets or get_current_street.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to mapOf(
                    "query" to mapOf("type" to "string", "description" to "Address, street, or place name to geocode.")
                ),
                "required" to listOf("query")
            )
        ),
        McpToolDefinition(
            name = "get_recalculate_status",
            description = "Returns the current status of the async street coverage recalculation job.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to emptyMap<String, Any>()
            )
        ),
        McpToolDefinition(
            name = "get_pipeline_status",
            description = "Returns the current status of the post-import sequential pipeline, including suggestedPbfCountries to download for faster imports.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to emptyMap<String, Any>()
            )
        ),
        McpToolDefinition(
            name = "get_recent_alerts",
            description = "Returns recent backend WARN/ERROR/INFO alerts from the bounded in-memory ring buffer.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to mapOf(
                    "limit" to mapOf("type" to "integer", "description" to "Max alerts to return (1-50, default 20).")
                )
            )
        ),
        McpToolDefinition(
            name = "get_batch_upload_status",
            description = "Returns the current status of the batch upload watcher queue and up to 20 most recent errors.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to emptyMap<String, Any>()
            )
        ),
        McpToolDefinition(
            name = "list_users",
            description = "Lists registered users (id, username, role, enabled, createdAt, lastLoginAt) without passwords or tokens.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to emptyMap<String, Any>()
            )
        ),
        McpToolDefinition(
            name = "count_user_activities",
            description = "Returns the exact activity count for a specific user (by username or userId, defaulting to userId=1 if omitted), optionally filtered by year or ISO-8601 from/to dates.",
            inputSchema = mapOf(
                "type" to "object",
                "properties" to mapOf(
                    "username" to mapOf("type" to "string", "description" to "Username (case-insensitive)."),
                    "userId" to mapOf("type" to "integer", "description" to "User ID (alternative to username)."),
                    "year" to mapOf("type" to "integer", "description" to "Optional year filter (e.g. 2026)."),
                    "from" to mapOf("type" to "string", "description" to "Optional start date (ISO-8601)."),
                    "to" to mapOf("type" to "string", "description" to "Optional end date (ISO-8601).")
                )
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
            val limit = ((arguments["limit"] as? Number)?.toInt() ?: 50).coerceIn(1, 200)
            val streets = activityService.getActivityStreets(activityId)
            toJsonResult(
                mapOf(
                    "total" to streets.size,
                    "returned" to streets.take(limit).size,
                    "truncated" to (streets.size > limit),
                    "streets" to streets.take(limit)
                )
            )
        }
        "get_nearby_streets" -> {
            val lat = (arguments["lat"] as? Number)?.toDouble()
                ?: return McpToolResult.Error("Missing or invalid required parameter: lat")
            val lon = (arguments["lon"] as? Number)?.toDouble()
                ?: return McpToolResult.Error("Missing or invalid required parameter: lon")
            val radius = ((arguments["radiusMeters"] as? Number)?.toDouble() ?: 300.0).coerceIn(10.0, 2000.0)
            val limit = ((arguments["limit"] as? Number)?.toInt() ?: 50).coerceIn(1, 200)
            val streets = streetCoverageService.getNearbyStreets(lat, lon, radius)
            toJsonResult(
                mapOf(
                    "total" to streets.size,
                    "returned" to streets.take(limit).size,
                    "truncated" to (streets.size > limit),
                    "streets" to streets.take(limit)
                )
            )
        }
        "get_city_yearly_stats" -> {
            val year = (arguments["year"] as? Number)?.toInt()
            val explicitCityId = (arguments["cityId"] as? Number)?.toLong()
            val cityName = arguments["cityName"] as? String
            val resolvedCity = when {
                explicitCityId != null -> streetCoverageService.getCityCoverageSummaries().firstOrNull { it.cityId == explicitCityId }
                !cityName.isNullOrBlank() -> streetCoverageService.getCityCoverageSummaries().firstOrNull {
                    it.cityName.equals(cityName.trim(), ignoreCase = true)
                }
                else -> return McpToolResult.Error("Provide either cityId or cityName")
            } ?: return McpToolResult.Error("City not found")
            val stats = streetCoverageService.getCityYearlyStats(resolvedCity.cityId, year)
            toJsonResult(
                mapOf(
                    "cityId" to resolvedCity.cityId,
                    "cityName" to resolvedCity.cityName,
                    "yearFilter" to year,
                    "yearlyStats" to stats
                )
            )
        }
        "get_almost_finished_streets" -> {
            val limit = ((arguments["limit"] as? Number)?.toInt() ?: 30).coerceIn(1, 100)
            val streets = streetCoverageService.getAlmostFinishedStreets()
            toJsonResult(
                mapOf(
                    "total" to streets.size,
                    "returned" to streets.take(limit).size,
                    "truncated" to (streets.size > limit),
                    "streets" to streets.take(limit)
                )
            )
        }
        "get_current_street" -> {
            val lat = (arguments["lat"] as? Number)?.toDouble()
                ?: return McpToolResult.Error("Missing or invalid required parameter: lat")
            val lon = (arguments["lon"] as? Number)?.toDouble()
                ?: return McpToolResult.Error("Missing or invalid required parameter: lon")
            val street = streetCoverageService.getCurrentStreet(lat, lon)
                ?: return McpToolResult.Error("No street found near ($lat, $lon)")
            toJsonResult(street)
        }
        "geocode_address" -> {
            val query = (arguments["query"] as? String)?.trim().orEmpty()
            if (query.isEmpty()) {
                return McpToolResult.Error("Missing or invalid required parameter: query")
            }
            val result = streetCoverageService.geocodeAddress(query)
                ?: return McpToolResult.Error("Address not found: $query")
            toJsonResult(result)
        }
        "get_recalculate_status" -> toJsonResult(streetCoverageService.getRecalculateStatus())
        "get_pipeline_status" -> toJsonResult(importPipelineService.getStatus())
        "get_recent_alerts" -> {
            val limit = ((arguments["limit"] as? Number)?.toInt() ?: 20).coerceIn(1, 50)
            toJsonResult(appAlertService.listRecent(limit))
        }
        "get_batch_upload_status" -> {
            val status = batchUploadWatcherService.getStatus()
            val trimmedErrors = status.recentErrors.takeLast(20)
            toJsonResult(
                status.copy(recentErrors = trimmedErrors)
            )
        }
        "list_users" -> toJsonResult(authService.listUsers())
        "count_user_activities" -> {
            val explicitUserId = (arguments["userId"] as? Number)?.toLong()
            val username = (arguments["username"] as? String)?.trim()
            val users = authService.listUsers()
            val user = when {
                explicitUserId != null -> users.firstOrNull { it.id == explicitUserId }
                !username.isNullOrEmpty() -> users.firstOrNull { it.username.equals(username, ignoreCase = true) }
                else -> users.firstOrNull { it.id == 1L }
            } ?: return McpToolResult.Error("User not found")
            val year = (arguments["year"] as? Number)?.toInt()
            val from = (arguments["from"] as? String)?.trim()?.ifEmpty { null }
                ?: year?.let { "$it-01-01" }
            val to = (arguments["to"] as? String)?.trim()?.ifEmpty { null }
                ?: year?.let { "$it-12-31" }
            val count = activityService.countActivities(userId = user.id, from = from, to = to)
            toJsonResult(
                mapOf(
                    "userId" to user.id,
                    "username" to user.username,
                    "year" to year,
                    "from" to from,
                    "to" to to,
                    "count" to count
                )
            )
        }
        else -> McpToolResult.Error("Unknown tool: $name")
    }

    private fun toJsonResult(payload: Any): McpToolResult =
        McpToolResult.Success(objectMapper.writeValueAsString(payload))
}
