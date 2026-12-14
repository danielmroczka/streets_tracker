package com.streetstracker.routing

import java.util.Random

internal data class EdgeScoringContext(
    val edge: GraphEdge,
    val dStart: Double,
    val localRingM: Double,
    val alreadyInRoute: Boolean,
    val lastStreetName: String?,
    val currentDistM: Double,
    val nextDist: Double,
    val effectiveMaxBudgetM: Double,
    val hasExplicitEnd: Boolean,
    val currentKey: String,
    val startKey: String,
    val returnDist: Double,
    val distToTarget: Map<String, Double>,
    val streetTotalUncovered: Map<String, Double>,
    val longStreetThreshold: Double,
    val rng: Random?
)

internal interface RouteModeStrategy {
    val modeKey: String
    val preferCloseToStart: Boolean get() = false
    val isCompleteNLike: Boolean get() = false

    fun scoreEdge(ctx: EdgeScoringContext): Double

    fun isGoalReached(
        currentDistM: Double,
        targetM: Double,
        hasExplicitEnd: Boolean,
        currentKey: String,
        targetKey: String?,
        bestScore: Double,
        completedStreetsCount: Int,
        requestedStreets: Int
    ): Boolean {
        if (!hasExplicitEnd && currentDistM >= targetM) return true
        if (hasExplicitEnd && currentDistM >= targetM * 0.95 && bestScore <= 0.0) return true
        return false
    }
}

internal abstract class BaseRouteModeStrategy : RouteModeStrategy {
    protected fun baseComponents(
        ctx: EdgeScoringContext,
        newRewardMultiplier: Double,
        nearCompletionBonusHigh: Double,
        nearCompletionBonusMid: Double,
        jitterRange: Double
    ): Double {
        val edge = ctx.edge
        val newReward = if (ctx.alreadyInRoute) 0.0 else edge.uncoveredLengthM
        val repetitionPenalty = if (ctx.alreadyInRoute || edge.coveredRatio >= 0.95) {
            edge.lengthM * 3.0 + 400.0
        } else {
            edge.lengthM * edge.coveredRatio * 0.4
        }
        val uTurnPenalty = if (ctx.lastStreetName != null && edge.streetName == ctx.lastStreetName && ctx.alreadyInRoute) 300.0 else 0.0
        val sameStreetBonus = if (ctx.lastStreetName != null && edge.streetName == ctx.lastStreetName && !ctx.alreadyInRoute && edge.uncoveredLengthM > 0.0) 250.0 else 0.0
        val deadEndPenalty = if (!ctx.alreadyInRoute && edge.uncoveredLengthM > 0.0 && ctx.edgeIsDeadEnd) 150.0 else 0.0
        val nearCompletionBonus = if (!ctx.alreadyInRoute && edge.coveredRatio in 0.5..0.95) {
            nearCompletionBonusHigh
        } else if (!ctx.alreadyInRoute && edge.coveredRatio in 0.2..0.5) {
            nearCompletionBonusMid
        } else 0.0
        val jitter = if (ctx.rng != null) ctx.rng.nextDouble() * jitterRange else 0.0

        return newReward * newRewardMultiplier +
            sameStreetBonus +
            nearCompletionBonus -
            repetitionPenalty -
            uTurnPenalty -
            deadEndPenalty +
            (edge.lengthM * 0.1) +
            jitter
    }

    private val EdgeScoringContext.edgeIsDeadEnd: Boolean
        get() = false // Dead-end penalty is computed in RouteOptimizerService via adjacency if needed
}

internal class CompleteStreetsStrategy : BaseRouteModeStrategy() {
    override val modeKey = "complete"

    override fun scoreEdge(ctx: EdgeScoringContext): Double =
        baseComponents(
            ctx = ctx,
            newRewardMultiplier = 3.0,
            nearCompletionBonusHigh = 1000.0,
            nearCompletionBonusMid = 400.0,
            jitterRange = 700.0
        )
}

internal class MinRepeatStrategy : BaseRouteModeStrategy() {
    override val modeKey = "no_repeat"

    override fun scoreEdge(ctx: EdgeScoringContext): Double =
        baseComponents(
            ctx = ctx,
            newRewardMultiplier = 3.0,
            nearCompletionBonusHigh = 500.0,
            nearCompletionBonusMid = 200.0,
            jitterRange = 700.0
        )
}

internal class FillLocalAreaStrategy : BaseRouteModeStrategy() {
    override val modeKey = "local"
    override val preferCloseToStart = true

    override fun scoreEdge(ctx: EdgeScoringContext): Double {
        val base = baseComponents(
            ctx = ctx,
            newRewardMultiplier = 1.5,
            nearCompletionBonusHigh = 500.0,
            nearCompletionBonusMid = 200.0,
            jitterRange = 150.0
        )
        val localRingScore = if (ctx.dStart <= ctx.localRingM) {
            (ctx.localRingM - ctx.dStart) * 10.0 + 1200.0
        } else {
            -((ctx.dStart - ctx.localRingM) * 120.0)
        }
        return base + localRingScore
    }
}

internal class PointToPointStrategy : BaseRouteModeStrategy() {
    override val modeKey = "point_to_point"

    override fun scoreEdge(ctx: EdgeScoringContext): Double {
        val base = baseComponents(
            ctx = ctx,
            newRewardMultiplier = 3.0,
            nearCompletionBonusHigh = 500.0,
            nearCompletionBonusMid = 200.0,
            jitterRange = 700.0
        )
        val detourPenalty = if (ctx.hasExplicitEnd) {
            val curDistToTarget = ctx.distToTarget[ctx.currentKey] ?: 0.0
            val localDetour = ((ctx.edge.lengthM + ctx.returnDist) - curDistToTarget).coerceAtLeast(0.0) * 3.0
            val totalStartToEnd = (ctx.distToTarget[ctx.startKey] ?: 1.0).coerceAtLeast(1.0)
            val progressRatio = (ctx.nextDist / ctx.effectiveMaxBudgetM).coerceIn(0.0, 1.0)
            val expectedRemaining = totalStartToEnd * (1.0 - progressRatio)
            val pacingPenalty = (ctx.returnDist - expectedRemaining).coerceAtLeast(0.0) * 0.8
            localDetour + pacingPenalty
        } else 0.0
        return base - detourPenalty
    }

    override fun isGoalReached(
        currentDistM: Double,
        targetM: Double,
        hasExplicitEnd: Boolean,
        currentKey: String,
        targetKey: String?,
        bestScore: Double,
        completedStreetsCount: Int,
        requestedStreets: Int
    ): Boolean {
        if (super.isGoalReached(currentDistM, targetM, hasExplicitEnd, currentKey, targetKey, bestScore, completedStreetsCount, requestedStreets)) {
            return true
        }
        return hasExplicitEnd && currentKey == targetKey && bestScore <= 0.0
    }
}

internal open class CompleteNStreetsStrategy(
    override val modeKey: String = "complete_n"
) : BaseRouteModeStrategy() {
    override val preferCloseToStart = true
    override val isCompleteNLike = true

    override fun scoreEdge(ctx: EdgeScoringContext): Double {
        val base = baseComponents(
            ctx = ctx,
            newRewardMultiplier = 1.5,
            nearCompletionBonusHigh = 500.0,
            nearCompletionBonusMid = 200.0,
            jitterRange = 150.0
        )
        val distToStartPenalty = ctx.dStart * 0.05
        val shortStreetBonus = if (!ctx.alreadyInRoute && ctx.edge.uncoveredLengthM > 0.0) {
            (300.0 - ctx.edge.lengthM).coerceAtLeast(0.0) * 2.0
        } else 0.0
        val longStreetPenalty = if (!ctx.alreadyInRoute && ctx.edge.streetName.isNotBlank()) {
            ((ctx.streetTotalUncovered[ctx.edge.streetName] ?: 0.0) - ctx.longStreetThreshold).coerceAtLeast(0.0) * 0.8
        } else 0.0
        return base + shortStreetBonus - distToStartPenalty - longStreetPenalty
    }

    override fun isGoalReached(
        currentDistM: Double,
        targetM: Double,
        hasExplicitEnd: Boolean,
        currentKey: String,
        targetKey: String?,
        bestScore: Double,
        completedStreetsCount: Int,
        requestedStreets: Int
    ): Boolean = completedStreetsCount >= requestedStreets
}

internal class CompleteCityStrategy : CompleteNStreetsStrategy(modeKey = "complete_city")

internal object RouteModeStrategies {
    private val strategies: Map<String, RouteModeStrategy> = listOf(
        CompleteStreetsStrategy(),
        MinRepeatStrategy(),
        FillLocalAreaStrategy(),
        PointToPointStrategy(),
        CompleteNStreetsStrategy(),
        CompleteCityStrategy()
    ).associateBy { it.modeKey }

    fun resolve(mode: String): RouteModeStrategy =
        strategies[mode.trim().lowercase()] ?: strategies.getValue("complete")
}
