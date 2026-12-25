package com.streetstracker.api

import com.streetstracker.admin.RuntimeConfigService
import com.streetstracker.gpx.ActivityDto
import com.streetstracker.gpx.ActivityService
import com.streetstracker.gpx.ImportSummary
import org.junit.jupiter.api.Test
import java.time.Instant
import org.mockito.ArgumentMatchers.anyList
import org.mockito.Mockito.mock
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import org.springframework.http.MediaType
import org.springframework.mock.web.MockMultipartFile
import org.springframework.test.web.servlet.delete
import org.springframework.test.web.servlet.get
import org.springframework.test.web.servlet.multipart
import org.springframework.test.web.servlet.setup.MockMvcBuilders

class ActivityControllerTest {

    private val activityService = mock(ActivityService::class.java)
    private val runtimeConfigService = mock(RuntimeConfigService::class.java)
    private val mockMvc = MockMvcBuilders.standaloneSetup(
        ActivityController(activityService, runtimeConfigService)
    ).build()

    @Test
    fun `GET activities uses runtime default limit when limit param is omitted`() {
        `when`(runtimeConfigService.getActivityListDefaultLimit()).thenReturn(150)
        `when`(activityService.listActivities(150, 0, null, null)).thenReturn(
            listOf(
                ActivityDto(
                    id = 1L,
                    name = "Morning Walk",
                    activityType = "walking",
                    startedAt = null,
                    distanceM = 4200.0,
                    importedAt = Instant.now()
                )
            )
        )

        mockMvc.get("/api/v1/activities")
            .andExpect {
                status { isOk() }
                jsonPath("$[0].id") { value(1) }
                jsonPath("$[0].name") { value("Morning Walk") }
            }

        verify(activityService).listActivities(150, 0, null, null)
    }

    @Test
    fun `POST upload returns 409 Conflict when all files are duplicates`() {
        `when`(activityService.uploadFiles(anyList(), org.mockito.ArgumentMatchers.eq(1L))).thenReturn(
            ImportSummary(totalFilesScanned = 1, imported = 0, skippedDuplicates = 1, skippedInvalid = 0)
        )

        val file = MockMultipartFile("files", "dup.gpx", "application/gpx+xml", "<gpx/>".toByteArray())
        mockMvc.multipart("/api/v1/activities/upload") {
            file(file)
        }.andExpect {
            status { isConflict() }
            jsonPath("$.skippedDuplicates") { value(1) }
        }
    }

    @Test
    fun `POST upload returns 200 OK when activities are imported`() {
        `when`(activityService.uploadFiles(anyList(), org.mockito.ArgumentMatchers.eq(1L))).thenReturn(
            ImportSummary(totalFilesScanned = 2, imported = 2, skippedDuplicates = 0, skippedInvalid = 0)
        )

        val file = MockMultipartFile("files", "walk.gpx", "application/gpx+xml", "<gpx/>".toByteArray())
        mockMvc.multipart("/api/v1/activities/upload") {
            file(file)
        }.andExpect {
            status { isOk() }
            jsonPath("$.imported") { value(2) }
        }
    }

    @Test
    fun `DELETE batch forwards ids and returns deleted count`() {
        `when`(activityService.deleteActivities(listOf(4L, 9L))).thenReturn(2)

        mockMvc.delete("/api/v1/activities") {
            contentType = MediaType.APPLICATION_JSON
            content = """{"ids":[4,9]}"""
        }.andExpect {
            status { isOk() }
            jsonPath("$.deleted") { value(2) }
        }
    }
}
