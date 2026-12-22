package com.streetstracker.mcp

import org.springframework.http.HttpStatus
import org.springframework.http.ResponseEntity
import org.springframework.web.bind.annotation.GetMapping
import org.springframework.web.bind.annotation.PostMapping
import org.springframework.web.bind.annotation.RequestBody
import org.springframework.web.bind.annotation.RestController

data class JsonRpcRequest(
    val jsonrpc: String = "2.0",
    val id: Any? = null,
    val method: String,
    val params: Map<String, Any?>? = null
)

data class JsonRpcError(
    val code: Int,
    val message: String
)

data class JsonRpcResponse(
    val jsonrpc: String = "2.0",
    val id: Any? = null,
    val result: Any? = null,
    val error: JsonRpcError? = null
)

@RestController
class McpController(
    private val mcpToolService: McpToolService
) {
    @GetMapping("/mcp")
    fun info(): ResponseEntity<Map<String, Any>> =
        ResponseEntity.status(HttpStatus.METHOD_NOT_ALLOWED).body(
            mapOf(
                "name" to "streets-tracker-mcp",
                "transport" to "streamable-http",
                "message" to "Use POST /mcp with a JSON-RPC 2.0 body (e.g. method: initialize, tools/list, tools/call)."
            )
        )

    @PostMapping("/mcp")
    fun handle(@RequestBody request: JsonRpcRequest): ResponseEntity<Any> = when (request.method) {
        "initialize" -> ResponseEntity.ok(
            JsonRpcResponse(
                id = request.id,
                result = mapOf(
                    "protocolVersion" to "2024-11-05",
                    "capabilities" to mapOf("tools" to emptyMap<String, Any>()),
                    "serverInfo" to mapOf(
                        "name" to "streets-tracker-mcp",
                        "version" to "0.1.0"
                    )
                )
            )
        )
        "notifications/initialized" -> ResponseEntity.accepted().build()
        "ping" -> ResponseEntity.ok(JsonRpcResponse(id = request.id, result = emptyMap<String, Any>()))
        "tools/list" -> ResponseEntity.ok(
            JsonRpcResponse(
                id = request.id,
                result = mapOf("tools" to mcpToolService.listTools())
            )
        )
        "tools/call" -> handleToolCall(request)
        else -> ResponseEntity.ok(
            JsonRpcResponse(
                id = request.id,
                error = JsonRpcError(code = -32601, message = "Method not found: ${request.method}")
            )
        )
    }

    @Suppress("UNCHECKED_CAST")
    private fun handleToolCall(request: JsonRpcRequest): ResponseEntity<Any> {
        val params = request.params.orEmpty()
        val toolName = params["name"] as? String
            ?: return ResponseEntity.ok(
                JsonRpcResponse(
                    id = request.id,
                    error = JsonRpcError(code = -32602, message = "Missing tool name")
                )
            )
        val arguments = (params["arguments"] as? Map<String, Any?>).orEmpty()
        val toolResult = mcpToolService.callTool(toolName, arguments)
        val payload = when (toolResult) {
            is McpToolResult.Success -> mapOf(
                "content" to listOf(mapOf("type" to "text", "text" to toolResult.text)),
                "isError" to false
            )
            is McpToolResult.Error -> mapOf(
                "content" to listOf(mapOf("type" to "text", "text" to toolResult.message)),
                "isError" to true
            )
        }
        return ResponseEntity.ok(JsonRpcResponse(id = request.id, result = payload))
    }
}
