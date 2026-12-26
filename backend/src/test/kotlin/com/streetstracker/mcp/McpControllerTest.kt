package com.streetstracker.mcp

import com.fasterxml.jackson.module.kotlin.jacksonObjectMapper
import com.streetstracker.admin.AppAlertService
import com.streetstracker.admin.ImportPipelineService
import com.streetstracker.auth.AuthService
import com.streetstracker.coverage.StreetCoverageService
import com.streetstracker.gpx.ActivityService
import com.streetstracker.gpx.BatchUploadStatusDto
import com.streetstracker.gpx.BatchUploadWatcherService
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`
import org.springframework.http.HttpStatus

class McpControllerTest {

    private val streetCoverageService: StreetCoverageService = mock(StreetCoverageService::class.java)
    private val activityService: ActivityService = mock(ActivityService::class.java)
    private val batchUploadWatcherService: BatchUploadWatcherService = mock(BatchUploadWatcherService::class.java)
    private val appAlertService: AppAlertService = AppAlertService()
    private val importPipelineService: ImportPipelineService = mock(ImportPipelineService::class.java)
    private val authService: AuthService = mock(AuthService::class.java)
    private val toolService = McpToolService(
        streetCoverageService = streetCoverageService,
        activityService = activityService,
        batchUploadWatcherService = batchUploadWatcherService,
        appAlertService = appAlertService,
        importPipelineService = importPipelineService,
        authService = authService,
        objectMapper = jacksonObjectMapper()
    )
    private val controller = McpController(toolService)

    @Test
    fun `initialize returns protocol version and server info`() {
        val response = controller.handle(JsonRpcRequest(id = 1, method = "initialize"))
        assertEquals(HttpStatus.OK, response.statusCode)
        val body = response.body as JsonRpcResponse
        assertEquals(1, body.id)
        val result = body.result as Map<*, *>
        assertEquals("2024-11-05", result["protocolVersion"])
        assertNotNull(result["serverInfo"])
    }

    @Test
    fun `tools list returns read-only MVP tools`() {
        val response = controller.handle(JsonRpcRequest(id = 2, method = "tools/list"))
        val body = response.body as JsonRpcResponse
        val result = body.result as Map<*, *>
        @Suppress("UNCHECKED_CAST")
        val tools = result["tools"] as List<McpToolDefinition>
        assertTrue(tools.any { it.name == "get_city_coverage" })
        assertTrue(tools.any { it.name == "get_batch_upload_status" })
        assertTrue(tools.any { it.name == "get_nearby_streets" })
        assertTrue(tools.any { it.name == "get_city_yearly_stats" })
        assertTrue(tools.any { it.name == "get_almost_finished_streets" })
        assertTrue(tools.any { it.name == "geocode_address" })
        assertTrue(tools.any { it.name == "get_recalculate_status" })
        assertTrue(tools.any { it.name == "get_pipeline_status" })
        assertTrue(tools.any { it.name == "get_recent_alerts" })
        assertTrue(tools.any { it.name == "list_users" })
        assertTrue(tools.any { it.name == "count_user_activities" })
        assertEquals(15, tools.size)
    }

    @Test
    fun `tools call returns batch upload status`() {
        `when`(batchUploadWatcherService.getStatus()).thenReturn(
            BatchUploadStatusDto(
                enabled = true,
                running = true,
                uploadDir = "/batch/upload",
                pendingCount = 5,
                completedCount = 10,
                errorCount = 1,
                lastProcessedFile = "run.gpx",
                lastError = "bad.gpx: invalid"
            )
        )

        val response = controller.handle(
            JsonRpcRequest(
                id = 3,
                method = "tools/call",
                params = mapOf("name" to "get_batch_upload_status", "arguments" to emptyMap<String, Any>())
            )
        )
        val body = response.body as JsonRpcResponse
        val result = body.result as Map<*, *>
        assertFalse(result["isError"] as Boolean)
        @Suppress("UNCHECKED_CAST")
        val content = result["content"] as List<Map<String, Any>>
        assertTrue((content.first()["text"] as String).contains("run.gpx"))
    }

    @Test
    fun `tools call returns error for missing required argument`() {
        val response = controller.handle(
            JsonRpcRequest(
                id = 4,
                method = "tools/call",
                params = mapOf("name" to "get_activity_streets", "arguments" to emptyMap<String, Any>())
            )
        )
        val body = response.body as JsonRpcResponse
        val result = body.result as Map<*, *>
        assertTrue(result["isError"] as Boolean)
    }

    @Test
    fun `unknown method returns json-rpc method not found`() {
        val response = controller.handle(JsonRpcRequest(id = 5, method = "unknown/method"))
        val body = response.body as JsonRpcResponse
        assertEquals(-32601, body.error?.code)
    }

    @Test
    fun `get mcp returns 405 with usage hint`() {
        val response = controller.info()
        assertEquals(HttpStatus.METHOD_NOT_ALLOWED, response.statusCode)
        assertEquals("streets-tracker-mcp", response.body?.get("name"))
    }
}
