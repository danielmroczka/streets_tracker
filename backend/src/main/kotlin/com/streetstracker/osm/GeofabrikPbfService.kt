package com.streetstracker.osm

import com.fasterxml.jackson.databind.ObjectMapper
import jakarta.annotation.PreDestroy
import org.slf4j.LoggerFactory
import org.springframework.beans.factory.annotation.Value
import org.springframework.jdbc.core.JdbcTemplate
import org.springframework.stereotype.Service
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.Paths
import java.nio.file.StandardCopyOption
import java.time.Duration
import java.time.Instant
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

data class PbfCountryStatusDto(
    val country: String,
    val geofabrikUrl: String?,
    val fileName: String?,
    val downloaded: Boolean,
    val fileSizeBytes: Long?,
    val lastModified: String?,
    val status: String,
    val progressMessage: String?,
    val remoteLastModified: String? = null,
    val updateAvailable: Boolean = false
)

@Service
class GeofabrikPbfService(
    private val jdbcTemplate: JdbcTemplate,
    private val objectMapper: ObjectMapper,
    @param:Value("\${streets.pbf.dir:./data/pbf}") private val pbfDirConfig: String
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val executor = Executors.newSingleThreadExecutor()

    @PreDestroy
    fun shutdown() {
        executor.shutdownNow()
    }
    private val httpClient = HttpClient.newBuilder()
        .connectTimeout(Duration.ofSeconds(15))
        .followRedirects(HttpClient.Redirect.ALWAYS)
        .build()

    private val countryStates = ConcurrentHashMap<String, Pair<String, String?>>()
    private val pausedCountries = ConcurrentHashMap.newKeySet<String>()
    private val dynamicIndex = ConcurrentHashMap<String, String>()
    @Volatile
    private var dynamicIndexLoadedAtMs: Long = 0L

    private val geofabrikMap: Map<String, String> = buildMap {
        fun add(path: String, vararg aliases: String) {
            val url = "https://download.geofabrik.de/$path-latest.osm.pbf"
            aliases.forEach { put(it, url) }
        }
        add("europe/poland", "poland", "polska")
        add("europe/germany", "germany", "deutschland")
        add("europe/great-britain", "united kingdom", "uk", "great britain")
        add("europe/france", "france")
        add("europe/czech-republic", "czechia", "czech republic", "česko")
        add("europe/slovakia", "slovakia", "slovensko")
        add("europe/austria", "austria", "österreich")
        add("europe/italy", "italy", "italia")
        add("europe/spain", "spain", "españa")
        add("europe/netherlands", "netherlands", "nederland")
        add("europe/belgium", "belgium", "belgië / belgique / belgien")
        add("europe/switzerland", "switzerland", "schweiz / suisse / svizzera / svizra")
        add("europe/liechtenstein", "liechtenstein")
        add("europe/sweden", "sweden", "sverige")
        add("europe/norway", "norway", "norge")
        add("europe/denmark", "denmark", "danmark")
        add("europe/finland", "finland", "suomi / finland")
        add("europe/lithuania", "lithuania", "lietuva")
        add("europe/latvia", "latvia", "latvija")
        add("europe/estonia", "estonia", "eesti")
        add("europe/ukraine", "ukraine", "україна")
        add("europe/hungary", "hungary", "magyarország")
        add("europe/romania", "romania", "românia")
        add("europe/croatia", "croatia", "hrvatska")
        add("europe/slovenia", "slovenia", "slovenija")
        add("europe/portugal", "portugal")
        add("europe/ireland-and-northern-ireland", "ireland", "éire / ireland")
        add("europe/greece", "greece", "ελλάδα")
        add("europe/luxembourg", "luxembourg")
        add("north-america/us", "united states", "usa")
        add("north-america/canada", "canada")
    }

    private fun pbfDir(): Path {
        val dir = Paths.get(pbfDirConfig).toAbsolutePath().normalize()
        Files.createDirectories(dir)
        return dir
    }

    private fun ensureDynamicIndex() {
        val now = System.currentTimeMillis()
        if (dynamicIndex.isNotEmpty() && now - dynamicIndexLoadedAtMs < 24 * 60 * 60 * 1000L) return
        runCatching {
            val req = HttpRequest.newBuilder()
                .uri(URI.create("https://download.geofabrik.de/index-v1-nogeom.json"))
                .timeout(Duration.ofSeconds(15))
                .GET()
                .build()
            val resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString())
            if (resp.statusCode() in 200..299) {
                val features = objectMapper.readTree(resp.body()).path("features")
                for (f in features) {
                    val props = f.path("properties")
                    val name = props.path("name").asText("").trim().lowercase()
                    val pbfUrl = props.path("urls").path("pbf").asText("").trim()
                    if (name.isNotEmpty() && pbfUrl.isNotEmpty()) {
                        dynamicIndex[name] = pbfUrl
                    }
                }
                dynamicIndexLoadedAtMs = now
                log.info("Loaded {} entries from Geofabrik index-v1-nogeom.json", dynamicIndex.size)
            }
        }.onFailure { log.debug("Could not fetch Geofabrik index: {}", it.message) }
    }

    private fun resolveUrl(country: String): String? {
        val key = country.trim().lowercase()
        geofabrikMap[key]?.let { return it }
        ensureDynamicIndex()
        return dynamicIndex[key]
    }

    private fun resolveFilePath(country: String): Path? {
        val url = resolveUrl(country) ?: return null
        val fileName = url.substringAfterLast('/')
        return pbfDir().resolve(fileName)
    }

    fun listCountries(): List<PbfCountryStatusDto> {
        val countries = jdbcTemplate.queryForList(
            "SELECT DISTINCT country FROM cities WHERE country IS NOT NULL AND TRIM(country) <> '' ORDER BY country",
            String::class.java
        )
        return countries.map { country ->
            val url = resolveUrl(country)
            val path = resolveFilePath(country)
            val exists = path != null && Files.exists(path)
            val size = if (exists) runCatching { Files.size(path) }.getOrNull() else null
            val modified = if (exists) {
                runCatching { Instant.ofEpochMilli(Files.getLastModifiedTime(path).toMillis()).toString() }.getOrNull()
            } else null
            val (status, rawMsg) = countryStates[country] ?: ("idle" to null)
            val cacheReady = path != null && Files.exists(path) &&
                Files.exists(path.resolveSibling("${path.fileName}.boundaries.osm.pbf")) &&
                Files.exists(path.resolveSibling("${path.fileName}.streets.osm.pbf"))
            val msg = rawMsg ?: if (cacheReady) "PBF scan complete (ready for local import)" else null
            val cachedRemote = remoteUpdateCache[country]
            PbfCountryStatusDto(
                country = country,
                geofabrikUrl = url,
                fileName = path?.fileName?.toString(),
                downloaded = exists,
                fileSizeBytes = size,
                lastModified = modified,
                status = status,
                progressMessage = msg,
                remoteLastModified = cachedRemote?.first,
                updateAvailable = cachedRemote?.second ?: false
            )
        }
    }

    private val remoteUpdateCache = ConcurrentHashMap<String, Pair<String?, Boolean>>()

    /**
     * Sends lightweight HTTP HEAD requests to Geofabrik for all downloaded countries
     * and compares remote `Last-Modified` against local file timestamps.
     */
    fun checkForUpdates(): List<PbfCountryStatusDto> {
        val current = listCountries()
        for (item in current) {
            if (!item.downloaded || item.geofabrikUrl.isNullOrBlank()) continue
            runCatching {
                val req = HttpRequest.newBuilder(URI.create(item.geofabrikUrl))
                    .method("HEAD", HttpRequest.BodyPublishers.noBody())
                    .timeout(Duration.ofSeconds(10))
                    .build()
                val resp = httpClient.send(req, HttpResponse.BodyHandlers.discarding())
                val remoteHeader = resp.headers().firstValue("Last-Modified").orElse(null)
                val remoteInstant = remoteHeader?.let {
                    runCatching { ZonedDateTime.parse(it, DateTimeFormatter.RFC_1123_DATE_TIME).toInstant() }.getOrNull()
                }
                val localInstant = item.lastModified?.let { runCatching { Instant.parse(it) }.getOrNull() }
                val hasUpdate = remoteInstant != null && localInstant != null && remoteInstant.isAfter(localInstant)
                remoteUpdateCache[item.country] = (remoteInstant?.toString() to hasUpdate)
            }.onFailure { ex ->
                log.debug("Failed to check PBF update for {}: {}", item.country, ex.message)
            }
        }
        return listCountries()
    }

    fun startDownload(country: String): PbfCountryStatusDto {
        val url = resolveUrl(country) ?: error("No Geofabrik URL mapped for country '$country'")
        val target = pbfDir().resolve(url.substringAfterLast('/'))
        val current = countryStates[country]?.first
        if (current == "downloading" || current == "importing" || current == "queued") {
            return listCountries().first { it.country == country }
        }

        pausedCountries.remove(country)
        countryStates[country] = "queued" to "Queued for download..."
        executor.submit {
            val tmp = target.resolveSibling("${target.fileName}.tmp")
            try {
                if (pausedCountries.contains(country)) {
                    countryStates[country] = "paused" to "Paused"
                    return@submit
                }
                val existingBytes = if (Files.exists(tmp)) Files.size(tmp) else 0L
                countryStates[country] = "downloading" to if (existingBytes > 0) "Resuming from ${existingBytes / (1024 * 1024)} MB..." else "Starting download..."
                log.info("Downloading Geofabrik PBF for '{}' from {} (resumeOffset={})", country, url, existingBytes)
                val reqBuilder = HttpRequest.newBuilder()
                    .uri(URI.create(url))
                    .timeout(Duration.ofMinutes(60))
                    .GET()
                if (existingBytes > 0) {
                    reqBuilder.header("Range", "bytes=$existingBytes-")
                }
                val resp = httpClient.send(reqBuilder.build(), HttpResponse.BodyHandlers.ofInputStream())
                if (resp.statusCode() == 416 && existingBytes > 0) {
                    runCatching { resp.body().close() }
                    Files.deleteIfExists(tmp)
                    throw RuntimeException("Stale partial download cleared (HTTP 416); retry download")
                }
                if (resp.statusCode() !in 200..299) {
                    runCatching { resp.body().close() }
                    throw RuntimeException("HTTP ${resp.statusCode()} from Geofabrik")
                }
                val isResume = resp.statusCode() == 206 && existingBytes > 0
                val contentLen = resp.headers().firstValueAsLong("Content-Length").orElse(-1L)
                val totalBytes = if (contentLen > 0) (if (isResume) existingBytes + contentLen else contentLen) else -1L
                var downloaded = if (isResume) existingBytes else 0L
                val startTimeMs = System.currentTimeMillis()
                var lastReportMs = startTimeMs
                val buffer = ByteArray(1024 * 1024)
                val openOpts = if (isResume) {
                    arrayOf(java.nio.file.StandardOpenOption.CREATE, java.nio.file.StandardOpenOption.APPEND)
                } else {
                    arrayOf(java.nio.file.StandardOpenOption.CREATE, java.nio.file.StandardOpenOption.TRUNCATE_EXISTING)
                }
                resp.body().use { input ->
                    java.io.BufferedOutputStream(Files.newOutputStream(tmp, *openOpts), 1024 * 1024).use { output ->
                        while (true) {
                            if (pausedCountries.contains(country)) {
                                output.flush()
                                val mb = downloaded / (1024 * 1024)
                                val totalMb = if (totalBytes > 0) " / ${totalBytes / (1024 * 1024)} MB" else ""
                                countryStates[country] = "paused" to "Paused at $mb MB$totalMb"
                                log.info("Paused PBF download for '{}' at {} bytes", country, downloaded)
                                return@submit
                            }
                            val read = input.read(buffer)
                            if (read == -1) break
                            output.write(buffer, 0, read)
                            downloaded += read
                            val now = System.currentTimeMillis()
                            if (now - lastReportMs >= 1000L) {
                                lastReportMs = now
                                val elapsedSec = ((now - startTimeMs) / 1000.0).coerceAtLeast(0.1)
                                val sessionBytes = downloaded - (if (isResume) existingBytes else 0L)
                                val speedMbPerSec = (sessionBytes / (1024.0 * 1024.0)) / elapsedSec
                                val mb = downloaded / (1024 * 1024)
                                val totalMb = if (totalBytes > 0) " / ${totalBytes / (1024 * 1024)} MB" else ""
                                val etaStr = if (totalBytes > 0 && speedMbPerSec > 0.05) {
                                    val remSec = (((totalBytes - downloaded) / (1024.0 * 1024.0)) / speedMbPerSec).toLong()
                                    if (remSec >= 60) " • ETA ${remSec / 60}m ${remSec % 60}s" else " • ETA ${remSec}s"
                                } else ""
                                val speedStr = String.format(java.util.Locale.US, " • %.1f MB/s", speedMbPerSec)
                                countryStates[country] = "downloading" to "Downloaded $mb MB$totalMb$speedStr$etaStr"
                            }
                        }
                    }
                }
                runCatching {
                    Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
                }.onFailure {
                    Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING)
                }
                remoteUpdateCache.remove(country)
                countryStates[country] = "idle" to "Downloaded (${downloaded / (1024 * 1024)} MB)"
                log.info("Finished downloading PBF for '{}' ({} bytes)", country, downloaded)
            } catch (e: Exception) {
                if (!pausedCountries.contains(country)) {
                    countryStates[country] = "error" to "Download failed: ${e.message}"
                    log.warn("PBF download failed for '{}': {}", country, e.message)
                }
            }
        }
        return listCountries().first { it.country == country }
    }

    fun pauseDownload(country: String): PbfCountryStatusDto {
        pausedCountries.add(country)
        val current = countryStates[country]?.first
        if (current == "queued") {
            countryStates[country] = "paused" to "Paused (was queued)"
        }
        return listCountries().first { it.country == country }
    }

    fun resumeDownload(country: String): PbfCountryStatusDto = startDownload(country)

    fun startImport(country: String): PbfCountryStatusDto {
        val target = resolveFilePath(country) ?: error("No Geofabrik URL mapped for country '$country'")
        if (!Files.exists(target)) error("PBF file not downloaded for '$country'")
        val current = countryStates[country]?.first
        if (current == "downloading" || current == "importing") {
            return listCountries().first { it.country == country }
        }

        countryStates[country] = "importing" to "Checking osmium-tool..."
        executor.submit {
            try {
                val check = ProcessBuilder("osmium", "--version").redirectErrorStream(true).start()
                if (check.waitFor() != 0) {
                    throw RuntimeException("osmium-tool is not installed on host (install via: sudo apt install osmium-tool)")
                }

                countryStates[country] = "importing" to "Building boundaries cache from PBF..."
                ensureFilteredPbf(target, "boundaries", "r/boundary=administrative")
                countryStates[country] = "importing" to "Building streets cache from PBF..."
                ensureFilteredPbf(
                    target,
                    "streets",
                    "w/highway=residential,living_street,pedestrian,footway,tertiary,secondary,primary,unclassified"
                )
                countryStates[country] = "importing" to "Building routing connectors cache from PBF..."
                ensureFilteredPbf(
                    target,
                    "connectors",
                    CONNECTORS_OSMIUM_FILTER
                )
                countryStates[country] = "idle" to "PBF scan complete (ready for local import)"
            } catch (e: Exception) {
                countryStates[country] = "error" to "Import failed: ${e.message}"
                log.warn("PBF import failed for '{}': {}", country, e.message)
            }
        }
        return listCountries().first { it.country == country }
    }

    fun hasDownloadedPbf(country: String?): Boolean {
        if (country.isNullOrBlank()) return false
        val path = resolveFilePath(country) ?: return false
        return Files.exists(path)
    }

    private fun ensureFilteredPbf(sourcePbf: Path, suffix: String, filterExpr: String, force: Boolean = false): Path {
        val filtered = sourcePbf.resolveSibling("${sourcePbf.fileName}.$suffix.osm.pbf")
        if (!force && Files.exists(filtered) && Files.getLastModifiedTime(filtered) >= Files.getLastModifiedTime(sourcePbf)) {
            return filtered
        }
        val tmp = sourcePbf.resolveSibling("${sourcePbf.fileName}.$suffix.tmp.osm.pbf")
        log.info("Building cached {} PBF from {}...", suffix, sourcePbf.fileName)
        val exit = ProcessBuilder(
            "osmium", "tags-filter", sourcePbf.toString(), filterExpr, "-o", tmp.toString(), "--overwrite"
        ).redirectErrorStream(true).start().waitFor()
        if (exit != 0) {
            Files.deleteIfExists(tmp)
            error("osmium tags-filter ($suffix) exited with code $exit")
        }
        Files.move(tmp, filtered, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        return filtered
    }

    fun importCityFromPbf(cityName: String, country: String): OsmImportSummary? {
        val target = resolveFilePath(country) ?: return null
        if (!Files.exists(target)) return null
        val check = runCatching {
            ProcessBuilder("osmium", "--version").redirectErrorStream(true).start().waitFor()
        }.getOrDefault(-1)
        if (check != 0) {
            log.warn("Local PBF exists for '{}', but osmium-tool is not installed; falling back to Overpass", country)
            return null
        }

        return runCatching {
            val boundariesPbf = ensureFilteredPbf(target, "boundaries", "r/boundary=administrative")
            val streetsPbf = ensureFilteredPbf(
                target,
                "streets",
                "w/highway=residential,living_street,pedestrian,footway,tertiary,secondary,primary,unclassified"
            )

            // Find city bounding box from boundaries PBF
            val bProc = ProcessBuilder("osmium", "export", boundariesPbf.toString(), "-f", "geojsonseq")
                .redirectErrorStream(false).start()
            var bbox: DoubleArray? = null
            BufferedReader(InputStreamReader(bProc.inputStream)).use { reader ->
                var line: String?
                while (reader.readLine().also { line = it } != null) {
                    val clean = line?.trim()?.trimStart('\u001E').orEmpty()
                    if (clean.isEmpty()) continue
                    val node = objectMapper.readTree(clean)
                    val name = node.path("properties").path("name").asText("").trim()
                    if (!name.equals(cityName, ignoreCase = true)) continue
                    val geom = node.path("geometry")
                    var minLon = 180.0; var minLat = 90.0; var maxLon = -180.0; var maxLat = -90.0
                    fun scanCoords(arr: com.fasterxml.jackson.databind.JsonNode) {
                        if (arr.isArray && arr.size() >= 2 && arr[0].isNumber && arr[1].isNumber) {
                            val lon = arr[0].asDouble(); val lat = arr[1].asDouble()
                            if (lon < minLon) minLon = lon; if (lon > maxLon) maxLon = lon
                            if (lat < minLat) minLat = lat; if (lat > maxLat) maxLat = lat
                        } else if (arr.isArray) {
                            arr.forEach { scanCoords(it) }
                        }
                    }
                    scanCoords(geom.path("coordinates"))
                    if (minLon <= maxLon && minLat <= maxLat) {
                        bbox = doubleArrayOf(minLon, minLat, maxLon, maxLat)
                        break
                    }
                }
            }
            bProc.waitFor()
            val box = bbox ?: return@runCatching null

            val cityTmp = Files.createTempFile("city-", ".osm.pbf")
            try {
                val exExit = ProcessBuilder(
                    "osmium", "extract", "-b", "${box[0]},${box[1]},${box[2]},${box[3]}",
                    streetsPbf.toString(), "-o", cityTmp.toString(), "--overwrite"
                ).redirectErrorStream(true).start().waitFor()
                if (exExit != 0) return@runCatching null

                val sProc = ProcessBuilder("osmium", "export", cityTmp.toString(), "-f", "geojsonseq", "-a", "id")
                    .redirectErrorStream(false).start()
                val ways = mutableListOf<Triple<Long, String, List<Pair<Double, Double>>>>()
                val wayHighways = HashMap<Long, String?>()
                BufferedReader(InputStreamReader(sProc.inputStream)).use { reader ->
                    var line: String?
                    while (reader.readLine().also { line = it } != null) {
                        val clean = line?.trim()?.trimStart('\u001E').orEmpty()
                        if (clean.isEmpty()) continue
                        val node = objectMapper.readTree(clean)
                        val props = node.path("properties")
                        val streetName = props.path("name").asText("").trim()
                        if (streetName.isEmpty()) continue
                        val geom = node.path("geometry")
                        if (geom.path("type").asText() != "LineString") continue
                        val coords = geom.path("coordinates").mapNotNull { c ->
                            if (c.isArray && c.size() >= 2) c[1].asDouble() to c[0].asDouble() else null
                        }
                        if (coords.size < 2) continue
                        val osmWayId = props.path("@id").asLong(0L)
                        wayHighways[osmWayId] = props.path("highway").asText(null)
                        ways.add(Triple(osmWayId, streetName, coords))
                    }
                }
                sProc.waitFor()
                if (ways.isEmpty()) return@runCatching OsmImportSummary(0L, cityName, 0, 0)

                val cityId = jdbcTemplate.queryForObject(
                    "INSERT INTO cities (name, country) VALUES (?, ?) RETURNING id",
                    Long::class.java, cityName, country
                ) ?: error("Failed to insert city")
                val streetIds = HashMap<String, Long>()
                var segmentsCount = 0
                for ((osmWayId, streetName, coords) in ways) {
                    val streetId = streetIds.getOrPut(streetName) {
                        jdbcTemplate.queryForObject(
                            "INSERT INTO streets (city_id, name, highway) VALUES (?, ?, ?) RETURNING id",
                            Long::class.java, cityId, streetName, wayHighways[osmWayId]
                        ) ?: error("Failed to insert street")
                    }
                    val wkt = coords.joinToString(prefix = "LINESTRING(", postfix = ")", separator = ",") { (lat, lon) -> "$lon $lat" }
                    jdbcTemplate.update(
                        "INSERT INTO street_segments (street_id, osm_way_id, geom, length_m) VALUES (?, ?, ST_GeomFromText(?, 4326), ST_Length(ST_GeomFromText(?, 4326)::geography))",
                        streetId, osmWayId, wkt, wkt
                    )
                    segmentsCount++
                }
                jdbcTemplate.update(
                    "UPDATE streets s SET total_length_m = COALESCE((SELECT SUM(seg.length_m) FROM street_segments seg WHERE seg.street_id = s.id), 0) WHERE s.city_id = ?",
                    cityId
                )
                val connectorsCount = runCatching {
                    importCityConnectorsFromPbf(cityId, cityName, country)
                }.onFailure { ex ->
                    log.warn("Could not import routing connectors from PBF for '{}': {}", cityName, ex.message)
                }.getOrNull() ?: 0
                log.info(
                    "Imported '{}' ({}) from local PBF: streets={}, segments={}, connectors={}",
                    cityName, country, streetIds.size, segmentsCount, connectorsCount
                )
                OsmImportSummary(cityId, cityName, streetIds.size, segmentsCount)
            } finally {
                Files.deleteIfExists(cityTmp)
            }
        }.onFailure {
            log.warn("Local PBF extraction failed for '{}' ({}): {}; falling back to Overpass", cityName, country, it.message)
        }.getOrNull()
    }

    fun importCityConnectorsFromPbf(cityId: Long, cityName: String, country: String): Int? {
        val target = resolveFilePath(country) ?: return null
        if (!Files.exists(target)) return null
        val check = runCatching {
            ProcessBuilder("osmium", "--version").redirectErrorStream(true).start().waitFor()
        }.getOrDefault(-1)
        if (check != 0) {
            log.warn("Local PBF exists for '{}', but osmium-tool is not installed; falling back to Overpass for connectors", country)
            return null
        }

        return runCatching {
            val box = resolveCityBboxFromDb(cityId, bufferDeg = 0.005)
                ?: resolveCityBboxFromPbf(target, cityName)
                ?: return@runCatching null
            val connectorsPbf = ensureFilteredPbf(target, "connectors", CONNECTORS_OSMIUM_FILTER)
            val cityTmp = Files.createTempFile("city-connectors-", ".osm.pbf")
            try {
                val exExit = ProcessBuilder(
                    "osmium", "extract", "-b", "${box[0]},${box[1]},${box[2]},${box[3]}",
                    connectorsPbf.toString(), "-o", cityTmp.toString(), "--overwrite"
                ).redirectErrorStream(true).start().waitFor()
                if (exExit != 0) return@runCatching null

                val sProc = ProcessBuilder("osmium", "export", cityTmp.toString(), "-f", "geojsonseq", "-a", "id")
                    .redirectErrorStream(false).start()
                val connectors = mutableListOf<Triple<Long, String?, String>>()
                BufferedReader(InputStreamReader(sProc.inputStream)).use { reader ->
                    var line: String?
                    while (reader.readLine().also { line = it } != null) {
                        val clean = line?.trim()?.trimStart('\u001E').orEmpty()
                        if (clean.isEmpty()) continue
                        val node = objectMapper.readTree(clean)
                        val props = node.path("properties")
                        val highway = props.path("highway").asText("").trim().lowercase()
                        if (highway.isEmpty() || highway !in OsmImportService.CONNECTOR_HIGHWAYS) continue
                        val access = props.path("access").asText("").trim().lowercase()
                        val foot = props.path("foot").asText("").trim().lowercase()
                        if (access == "no" || foot == "no") continue
                        val name = props.path("name").asText("").trim()
                        if (name.isNotEmpty() && highway in OsmImportService.MAIN_STREET_HIGHWAYS) continue
                        val geom = node.path("geometry")
                        if (geom.path("type").asText() != "LineString") continue
                        val coords = geom.path("coordinates").mapNotNull { c ->
                            if (c.isArray && c.size() >= 2) c[1].asDouble() to c[0].asDouble() else null
                        }
                        if (coords.size < 2) continue
                        val osmWayId = props.path("@id").asLong(0L)
                        val wkt = coords.joinToString(prefix = "LINESTRING(", postfix = ")", separator = ",") { (lat, lon) -> "$lon $lat" }
                        connectors.add(Triple(osmWayId, highway, wkt))
                    }
                }
                sProc.waitFor()
                if (connectors.isEmpty()) return@runCatching 0
                val inserted = batchInsertConnectors(cityId, connectors)
                log.info("Imported {} routing connector(s) for '{}' ({}) from local PBF (candidates={})", inserted, cityName, country, connectors.size)
                inserted
            } finally {
                Files.deleteIfExists(cityTmp)
            }
        }.onFailure {
            log.warn("Local PBF connector extraction failed for '{}' ({}): {}; falling back to Overpass", cityName, country, it.message)
        }.getOrNull()
    }

    private fun resolveCityBboxFromDb(cityId: Long, bufferDeg: Double): DoubleArray? = runCatching {
        jdbcTemplate.query(
            """
            SELECT ST_XMin(ext) AS min_lon, ST_YMin(ext) AS min_lat,
                   ST_XMax(ext) AS max_lon, ST_YMax(ext) AS max_lat
            FROM (
                SELECT ST_Extent(seg.geom) AS ext
                FROM street_segments seg
                JOIN streets s ON s.id = seg.street_id
                WHERE s.city_id = ?
            ) sub
            WHERE ext IS NOT NULL
            """.trimIndent(),
            { rs, _ ->
                doubleArrayOf(
                    rs.getDouble("min_lon") - bufferDeg,
                    rs.getDouble("min_lat") - bufferDeg,
                    rs.getDouble("max_lon") + bufferDeg,
                    rs.getDouble("max_lat") + bufferDeg
                )
            },
            cityId
        ).firstOrNull()
    }.getOrNull()

    private fun resolveCityBboxFromPbf(sourcePbf: Path, cityName: String): DoubleArray? {
        val boundariesPbf = ensureFilteredPbf(sourcePbf, "boundaries", "r/boundary=administrative")
        val bProc = ProcessBuilder("osmium", "export", boundariesPbf.toString(), "-f", "geojsonseq")
            .redirectErrorStream(false).start()
        var bbox: DoubleArray? = null
        BufferedReader(InputStreamReader(bProc.inputStream)).use { reader ->
            var line: String?
            while (reader.readLine().also { line = it } != null) {
                val clean = line?.trim()?.trimStart('\u001E').orEmpty()
                if (clean.isEmpty()) continue
                val node = objectMapper.readTree(clean)
                val name = node.path("properties").path("name").asText("").trim()
                if (!name.equals(cityName, ignoreCase = true)) continue
                val geom = node.path("geometry")
                var minLon = 180.0; var minLat = 90.0; var maxLon = -180.0; var maxLat = -90.0
                fun scanCoords(arr: com.fasterxml.jackson.databind.JsonNode) {
                    if (arr.isArray && arr.size() >= 2 && arr[0].isNumber && arr[1].isNumber) {
                        val lon = arr[0].asDouble(); val lat = arr[1].asDouble()
                        if (lon < minLon) minLon = lon; if (lon > maxLon) maxLon = lon
                        if (lat < minLat) minLat = lat; if (lat > maxLat) maxLat = lat
                    } else if (arr.isArray) {
                        arr.forEach { scanCoords(it) }
                    }
                }
                scanCoords(geom.path("coordinates"))
                if (minLon <= maxLon && minLat <= maxLat) {
                    bbox = doubleArrayOf(minLon, minLat, maxLon, maxLat)
                    break
                }
            }
        }
        bProc.waitFor()
        return bbox
    }

    private fun batchInsertConnectors(cityId: Long, connectors: List<Triple<Long, String?, String>>): Int {
        val sql = """
            INSERT INTO routing_connectors (city_id, osm_way_id, highway, geom, length_m)
            VALUES (?, ?, ?, ST_GeomFromText(?, 4326), ST_Length(ST_GeomFromText(?, 4326)::geography))
            ON CONFLICT (city_id, osm_way_id) WHERE osm_way_id IS NOT NULL DO NOTHING
        """.trimIndent()
        var total = 0
        for (chunk in connectors.chunked(500)) {
            val counts = jdbcTemplate.batchUpdate(
                sql,
                chunk.map { (osmWayId, highway, wkt) ->
                    arrayOf<Any?>(cityId, osmWayId.takeIf { it > 0L }, highway, wkt, wkt)
                }
            )
            total += counts.count { it > 0 }
        }
        return total
    }

    companion object {
        private const val CONNECTORS_OSMIUM_FILTER =
            "w/highway=residential,living_street,pedestrian,footway,tertiary,secondary,primary,unclassified,service,track,path,cycleway,steps,trunk,trunk_link,primary_link,secondary_link,tertiary_link,bridleway,corridor,road"
    }

    fun deletePbf(country: String): PbfCountryStatusDto {
        val target = resolveFilePath(country) ?: error("No Geofabrik URL mapped for country '$country'")
        val current = countryStates[country]?.first
        if (current == "downloading" || current == "importing") {
            error("Cannot delete PBF while $current is in progress for '$country'")
        }
        Files.deleteIfExists(target)
        listOf("boundaries.osm.pbf", "streets.osm.pbf", "connectors.osm.pbf", "tmp").forEach { suffix ->
            runCatching { Files.deleteIfExists(target.resolveSibling("${target.fileName}.$suffix")) }
        }
        remoteUpdateCache.remove(country)
        countryStates[country] = "idle" to "Deleted from disk"
        log.info("Deleted PBF file for '{}': {}", country, target)
        return listCountries().first { it.country == country }
    }
}
