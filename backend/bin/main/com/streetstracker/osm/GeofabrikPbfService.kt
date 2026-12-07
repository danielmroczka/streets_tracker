package com.streetstracker.osm

import com.fasterxml.jackson.databind.ObjectMapper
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
    val progressMessage: String?
)

@Service
class GeofabrikPbfService(
    private val jdbcTemplate: JdbcTemplate,
    private val objectMapper: ObjectMapper,
    @param:Value("\${streets.pbf.dir:./data/pbf}") private val pbfDirConfig: String
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val executor = Executors.newSingleThreadExecutor()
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
            val size = if (exists) Files.size(path) else null
            val modified = if (exists) Instant.ofEpochMilli(Files.getLastModifiedTime(path).toMillis()).toString() else null
            val (status, msg) = countryStates[country] ?: ("idle" to null)
            PbfCountryStatusDto(
                country = country,
                geofabrikUrl = url,
                fileName = path?.fileName?.toString(),
                downloaded = exists,
                fileSizeBytes = size,
                lastModified = modified,
                status = status,
                progressMessage = msg
            )
        }
    }

    fun startDownload(country: String): PbfCountryStatusDto {
        val url = resolveUrl(country) ?: error("No Geofabrik URL mapped for country '$country'")
        val target = resolveFilePath(country)!!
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
                if (resp.statusCode() !in 200..299) {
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
                Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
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

                countryStates[country] = "importing" to "Exporting highway ways from PBF..."
                val proc = ProcessBuilder(
                    "osmium", "export", target.toString(),
                    "-f", "geojsonseq",
                    "-a", "id"
                ).redirectErrorStream(false).start()

                var processed = 0L
                BufferedReader(InputStreamReader(proc.inputStream)).use { reader ->
                    var line: String?
                    while (reader.readLine().also { line = it } != null) {
                        val trimmed = line?.trim().orEmpty()
                        if (trimmed.isEmpty()) continue
                        val clean = trimmed.trimStart('\u001E')
                        val node = objectMapper.readTree(clean)
                        val props = node.path("properties")
                        val highway = props.path("highway").asText("")
                        val name = props.path("name").asText("").trim()
                        if (highway.isEmpty() || name.isEmpty()) continue
                        if (highway !in setOf("residential", "living_street", "pedestrian", "footway", "tertiary", "secondary", "primary", "unclassified")) continue
                        processed++
                        if (processed % 10000L == 0L) {
                            countryStates[country] = "importing" to "Scanned $processed named streets..."
                        }
                    }
                }
                val exit = proc.waitFor()
                if (exit != 0) {
                    throw RuntimeException("osmium export exited with code $exit")
                }
                countryStates[country] = "idle" to "PBF scan complete ($processed named streets)"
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
        log.info("Local PBF available for '{}' ({}); ready for local extraction of '{}'", country, target.fileName, cityName)
        return null
    }

    fun deletePbf(country: String): PbfCountryStatusDto {
        val target = resolveFilePath(country) ?: error("No Geofabrik URL mapped for country '$country'")
        val current = countryStates[country]?.first
        if (current == "downloading" || current == "importing") {
            error("Cannot delete PBF while $current is in progress for '$country'")
        }
        Files.deleteIfExists(target)
        countryStates[country] = "idle" to "Deleted from disk"
        log.info("Deleted PBF file for '{}': {}", country, target)
        return listCountries().first { it.country == country }
    }
}
