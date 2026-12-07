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
    @Value("\${streets.pbf.dir:./data/pbf}") private val pbfDirConfig: String
) {
    private val log = LoggerFactory.getLogger(javaClass)
    private val executor = Executors.newSingleThreadExecutor()
    private val httpClient = HttpClient.newBuilder()
        .connectTimeout(Duration.ofSeconds(15))
        .followRedirects(HttpClient.Redirect.ALWAYS)
        .build()

    private val countryStates = ConcurrentHashMap<String, Pair<String, String?>>()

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

    private fun resolveUrl(country: String): String? =
        geofabrikMap[country.trim().lowercase()]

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
        if (current == "downloading" || current == "importing") {
            return listCountries().first { it.country == country }
        }

        countryStates[country] = "downloading" to "Starting download..."
        executor.submit {
            val tmp = target.resolveSibling("${target.fileName}.tmp")
            try {
                log.info("Downloading Geofabrik PBF for '{}' from {}", country, url)
                val req = HttpRequest.newBuilder()
                    .uri(URI.create(url))
                    .timeout(Duration.ofMinutes(60))
                    .GET()
                    .build()
                val resp = httpClient.send(req, HttpResponse.BodyHandlers.ofInputStream())
                if (resp.statusCode() !in 200..299) {
                    throw RuntimeException("HTTP ${resp.statusCode()} from Geofabrik")
                }
                val totalBytes = resp.headers().firstValueAsLong("Content-Length").orElse(-1L)
                var downloaded = 0L
                val buffer = ByteArray(64 * 1024)
                resp.body().use { input ->
                    Files.newOutputStream(tmp).use { output ->
                        while (true) {
                            val read = input.read(buffer)
                            if (read == -1) break
                            output.write(buffer, 0, read)
                            downloaded += read
                            if (downloaded % (10 * 1024 * 1024) < 64 * 1024) {
                                val mb = downloaded / (1024 * 1024)
                                val totalMb = if (totalBytes > 0) " / ${totalBytes / (1024 * 1024)} MB" else ""
                                countryStates[country] = "downloading" to "Downloaded $mb MB$totalMb"
                            }
                        }
                    }
                }
                Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
                countryStates[country] = "idle" to "Downloaded (${downloaded / (1024 * 1024)} MB)"
                log.info("Finished downloading PBF for '{}' ({} bytes)", country, downloaded)
            } catch (e: Exception) {
                Files.deleteIfExists(tmp)
                countryStates[country] = "error" to "Download failed: ${e.message}"
                log.warn("PBF download failed for '{}': {}", country, e.message)
            }
        }
        return listCountries().first { it.country == country }
    }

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
