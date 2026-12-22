# MCP Server (Model Context Protocol)

`streets_tracker` includes a built-in, lightweight **MCP Streamable HTTP** server inside the Spring Boot backend (`POST /mcp`).

It was designed to have:
- **Zero extra dependencies** (uses existing Spring Web + Jackson).
- **GraalVM Native Image friendliness** (no reflection-heavy proxies or third-party MCP SDKs).
- **Read-only MVP safety** (no mutating actions exposed yet).
- **Compact, LLM-friendly responses** (bounded lists and metadata to avoid blowing up model context windows).

---

## Architecture & Source Files

| File | Responsibility |
| --- | --- |
| `backend/src/main/kotlin/com/streetstracker/mcp/McpController.kt` | Exposes `POST /mcp` (JSON-RPC 2.0) and `GET /mcp` (`405 Method Not Allowed` with usage hint). |
| `backend/src/main/kotlin/com/streetstracker/mcp/McpToolService.kt` | Declares tool schemas and dispatches `tools/call` to existing Spring services. |
| `backend/src/main/kotlin/com/streetstracker/api/GlobalExceptionHandler.kt` | Maps `HttpRequestMethodNotSupportedException` to `405` and `HttpMessageNotReadableException` to `400` instead of `500`. |
| `backend/src/test/kotlin/com/streetstracker/mcp/McpControllerTest.kt` | Unit tests covering `initialize`, `tools/list`, `tools/call`, error handling, and `GET /mcp`. |

---

## Endpoint & Protocol

- **URL:** `POST http://<host>:8080/mcp`
- **Transport:** Streamable HTTP (`application/json`, JSON-RPC 2.0)
- **Protocol version:** `2024-11-05`
- **Server info:** `name: "streets-tracker-mcp"`, `version: "0.1.0"`

### Supported JSON-RPC Methods

| Method | Response |
| --- | --- |
| `initialize` | Returns `protocolVersion`, `capabilities: { tools: {} }`, and `serverInfo`. |
| `notifications/initialized` | Returns `202 Accepted`. |
| `ping` | Returns empty object `{}`. |
| `tools/list` | Returns the list of all available tool definitions and JSON schemas. |
| `tools/call` | Executes the named tool and returns `{ content: [{ type: "text", text: "<json>" }], isError: false/true }`. |
| Any other method | Returns JSON-RPC error `-32601 Method not found`. |

`GET /mcp` intentionally returns **`405 Method Not Allowed`** with a JSON hint instructing clients to use `POST /mcp`.

---

## Available Tools (Read-Only MVP)

### 1. `get_city_coverage`
- **Description:** Returns street coverage summaries for all tracked cities.
- **Parameters:** None.
- **Backend call:** `StreetCoverageService.getCityCoverageSummaries()`.

### 2. `count_activities`
- **Description:** Returns the exact total number of imported activities in one call. Always preferred over paginating `list_recent_activities`.
- **Parameters:** None.
- **Backend call:** `ActivityService.countActivities()`.
- **Output:** `{ "count": <long> }`.

### 3. `list_recent_activities`
- **Description:** Lists recently imported activities with optional pagination and date filters.
- **Parameters:**
  - `limit` (integer, optional, default `20`, clamped `1..100`)
  - `offset` (integer, optional, default `0`, min `0`)
  - `from` (string, optional, ISO-8601 start date)
  - `to` (string, optional, ISO-8601 end date)
- **Backend call:** `ActivityService.listActivities(limit, offset, from, to)`.

### 4. `get_activity_streets`
- **Description:** Returns completed and partially covered streets for a specific activity ID (capped to keep payloads compact).
- **Parameters:**
  - `activityId` (integer, **required**)
  - `limit` (integer, optional, default `50`, clamped `1..200`)
- **Backend call:** `ActivityService.getActivityStreets(activityId)`.
- **Output:** `{ "total", "returned", "truncated", "streets": [...] }`.

### 5. `get_nearby_streets`
- **Description:** Returns street coverage around the given coordinates within `radiusMeters` (capped to keep payloads compact).
- **Parameters:**
  - `lat` (number, **required**, WGS84 latitude)
  - `lon` (number, **required**, WGS84 longitude)
  - `radiusMeters` (number, optional, default `300`, clamped `10..2000`)
  - `limit` (integer, optional, default `50`, clamped `1..200`)
- **Backend call:** `StreetCoverageService.getNearbyStreets(lat, lon, radius)`.
- **Output:** `{ "total", "returned", "truncated", "streets": [...] }`.

### 6. `get_batch_upload_status`
- **Description:** Returns the current status of the batch upload watcher queue and up to 20 most recent errors.
- **Parameters:** None.
- **Backend call:** `BatchUploadWatcherService.getStatus()` with `recentErrors.takeLast(20)`.

### 7. `get_city_yearly_stats`
- **Description:** Returns per-year activity count and total distance (km) for a city. Accepts `cityId` or `cityName` (case-insensitive) and optional `year` (e.g. `2026`). Note: `street_coverage` currently stores cumulative coverage only, so this tool reports activity volume per year.
- **Parameters:**
  - `cityId` (integer, optional)
  - `cityName` (string, optional)
  - `year` (integer, optional, e.g. `2026`)
- **Backend call:** `StreetCoverageService.getCityYearlyStats(cityId, year)` (also exposed as `GET /api/v1/cities/{cityId}/yearly-stats?year=...`).

### 8. `get_almost_finished_streets`
- **Description:** Returns streets that are nearly completed so you can prioritize finishing them (capped to keep payloads compact).
- **Parameters:**
  - `limit` (integer, optional, default `30`, clamped `1..100`)
- **Backend call:** `StreetCoverageService.getAlmostFinishedStreets()`.
- **Output:** `{ "total", "returned", "truncated", "streets": [...] }`.

### 9. `get_current_street`
- **Description:** Returns the closest street and its coverage status at the given WGS84 coordinates.
- **Parameters:**
  - `lat` (number, **required**)
  - `lon` (number, **required**)
- **Backend call:** `StreetCoverageService.getCurrentStreet(lat, lon)`.

### 10. `geocode_address`
- **Description:** Geocodes an address, street, or place name into latitude/longitude coordinates. Useful before calling `get_nearby_streets` or `get_current_street`.
- **Parameters:**
  - `query` (string, **required**)
- **Backend call:** `StreetCoverageService.geocodeAddress(query)`.

### 11. `get_recalculate_status`
- **Description:** Returns the current status of the async street coverage recalculation job.
- **Parameters:** None.
- **Backend call:** `StreetCoverageService.getRecalculateStatus()`.

---

## Performance & Design Notes

- **Avoid pagination for counts:** `count_activities` explicitly instructs LLM clients not to paginate `list_recent_activities` when answering "how many activities" questions.
- **Bounded payloads:** `get_activity_streets` and `get_nearby_streets` cap returned lists (`default 50`, max `200`) and include `total`, `returned`, and `truncated` metadata.
- **Bounded search radius:** `get_nearby_streets` caps `radiusMeters` to `2000` m to avoid expensive queries and oversized JSON responses in dense cities.
- **Bounded error history:** `get_batch_upload_status` trims `recentErrors` to the last 20 entries so large batch imports do not flood context.

---

## Configuring in Antigravity

Edit the global MCP configuration file:
- **Windows:** `C:\Users\<username>\.gemini\config\mcp_config.json`
- **macOS / Linux:** `~/.gemini/config/mcp_config.json`

```json
{
  "mcpServers": {
    "streets-tracker": {
      "url": "http://inspiron:8080/mcp"
    }
  }
}
```

Use `http://localhost:8080/mcp` when running the backend on the same machine, then restart Antigravity to load the server.

---

## Quick Verification (PowerShell)

**List tools:**
```powershell
Invoke-RestMethod -Method Post -Uri "http://localhost:8080/mcp" `
  -ContentType "application/json" `
  -Body '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'
```

**Count activities:**
```powershell
Invoke-RestMethod -Method Post -Uri "http://localhost:8080/mcp" `
  -ContentType "application/json" `
  -Body '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"count_activities","arguments":{}}}'
```

**Check batch upload status:**
```powershell
Invoke-RestMethod -Method Post -Uri "http://localhost:8080/mcp" `
  -ContentType "application/json" `
  -Body '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_batch_upload_status","arguments":{}}}'
```

**Check nearby streets:**
```powershell
Invoke-RestMethod -Method Post -Uri "http://localhost:8080/mcp" `
  -ContentType "application/json" `
  -Body '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"get_nearby_streets","arguments":{"lat":50.0647,"lon":19.9450,"radiusMeters":300,"limit":20}}}'
```

**Check yearly stats for a city:**
```powershell
Invoke-RestMethod -Method Post -Uri "http://localhost:8080/mcp" `
  -ContentType "application/json" `
  -Body '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"get_city_yearly_stats","arguments":{"cityName":"Warszawa","year":2026}}}'
```
