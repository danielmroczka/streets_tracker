package com.streetstracker.events

data class ActivitiesImportedEvent(val activityIds: List<Long>)

data class ActivitiesDeletedEvent(val affectedSegmentIds: List<Long>)

object CoverageUpdatedEvent
