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
    val rng: Random?,
    val edgeIsDeadEnd: Boolean = false,
    val isImmediateUTurn: Boolean = false,
    val jitterScale: Double = 1.0,
    val streetRemainingUncoveredM: Double = 0.0,
    val streetCurrentRatio: Double = 0.0,
    val learnedWeights: LearnedWeights? = null
)

internal interface RouteModeStrategy {
    val modeKey: String
    val preferCloseToStart: Boolean get() = false
    val isCompleteNLike: Boolean get() = false
    val bridgeRepetitionMultiplier: Double get() = 25.0
    val bridgePartialCoveredMultiplier: Double get() = 10.0
    val bridgeStartBiasMultiplier: Double get() = 0.0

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
        jitterRange: Double,
        repetitionMultiplier: Double = 10.0,
        partialRepetitionMultiplier: Double = 2.0,
        uTurnMultiplier: Double = 5.0,
        deadEndMultiplier: Double = 3.0,
        sameStreetBonusValue: Double = 500.0
    ): Double {
        val w = ctx.learnedWeights
        val wNew = w?.newRewardMultiplier ?: 1.0
        val wRep = w?.repetitionMultiplier ?: 1.0
        val wComp = w?.completionBonusMultiplier ?: 1.0
        val edge = ctx.edge
        val hasNewWork = !ctx.alreadyInRoute && edge.uncoveredLengthM > 0.0
        val newReward = if (hasNewWork) edge.uncoveredLengthM else 0.0
        val repetitionPenalty = when {
            ctx.alreadyInRoute -> edge.lengthM * repetitionMultiplier * wRep
            edge.coveredRatio >= 0.9 -> edge.lengthM * repetitionMultiplier * wRep
            else -> edge.lengthM * edge.coveredRatio * partialRepetitionMultiplier * wRep
        }
        val uTurnPenalty = if (ctx.isImmediateUTurn) edge.lengthM * uTurnMultiplier else 0.0
        val sameStreetBonus = if (hasNewWork && edge.streetName.isNotBlank() && edge.streetName == ctx.lastStreetName) {
            sameStreetBonusValue
        } else 0.0
        val deadEndPenalty = if (ctx.edgeIsDeadEnd && !hasNewWork) {
            edge.lengthM * deadEndMultiplier
        } else 0.0
        val nearCompletionBonus = if (hasNewWork) {
            when {
                edge.coveredRatio in 0.5..0.99 -> nearCompletionBonusHigh * wComp
                edge.coveredRatio in 0.2..0.5 -> nearCompletionBonusMid * wComp
                else -> 0.0
            }
        } else 0.0
        val jitter = if (ctx.rng != null) ctx.rng.nextDouble() * jitterRange * ctx.jitterScale else 0.0

        return newReward * newRewardMultiplier * wNew +
            sameStreetBonus +
            nearCompletionBonus -
            repetitionPenalty -
            uTurnPenalty -
            deadEndPenalty +
            (edge.lengthM * 0.1) +
            jitter
    }
}

internal class CompleteStreetsStrategy : BaseRouteModeStrategy() {
    override val modeKey = "complete"

    override fun scoreEdge(ctx: EdgeScoringContext): Double {
        val hasNewWork = !ctx.alreadyInRoute && ctx.edge.uncoveredLengthM > 0.0
        val streetCloseBonus = if (hasNewWork && ctx.edge.streetName.isNotBlank()) {
            val ratioBonus = when {
                ctx.streetCurrentRatio >= 0.7 -> 3500.0
                ctx.streetCurrentRatio >= 0.45 -> 1800.0
                ctx.streetCurrentRatio > 0.1 -> 700.0
                else -> 0.0
            }
            val remainingBonus = if (ctx.streetRemainingUncoveredM in 1.0..250.0) 800.0 else 0.0
            ratioBonus + remainingBonus
        } else 0.0
        val gainEfficiency = if (hasNewWork) {
            (ctx.edge.uncoveredLengthM / ctx.edge.lengthM.coerceAtLeast(10.0)) * 600.0
        } else 0.0
        return streetCloseBonus + gainEfficiency + baseComponents(
            ctx = ctx,
            newRewardMultiplier = 3.0,
            nearCompletionBonusHigh = 1500.0,
            nearCompletionBonusMid = 700.0,
            jitterRange = 80.0,
            sameStreetBonusValue = 1800.0
        )
    }
}

internal class MinRepeatStrategy : BaseRouteModeStrategy() {
    override val modeKey = "no_repeat"
    override val bridgeRepetitionMultiplier = 18.0
    override val bridgePartialCoveredMultiplier = 8.0

    override fun scoreEdge(ctx: EdgeScoringContext): Double {
        val edge = ctx.edge
        // Prefer fresh streets while avoiding extreme bridge detours that inflate dead-end returns
        val freshBonus = if (!ctx.alreadyInRoute && edge.coveredRatio < 0.2 && edge.uncoveredLengthM > 0.0) {
            1400.0
        } else 0.0
        val gainEfficiency = if (!ctx.alreadyInRoute && edge.uncoveredLengthM > 0.0) {
            (edge.uncoveredLengthM / edge.lengthM.coerceAtLeast(10.0)) * 750.0
        } else 0.0
        return freshBonus + gainEfficiency + baseComponents(
            ctx = ctx,
            newRewardMultiplier = 8.0,
            nearCompletionBonusHigh = 0.0,
            nearCompletionBonusMid = 0.0,
            jitterRange = 80.0,
            repetitionMultiplier = 28.0,
            partialRepetitionMultiplier = 10.0,
            uTurnMultiplier = 15.0,
            deadEndMultiplier = 12.0,
            sameStreetBonusValue = 350.0
        )
    }
}

internal class FillLocalAreaStrategy : BaseRouteModeStrategy() {
    override val modeKey = "local"
    override val preferCloseToStart = true
    override val bridgeStartBiasMultiplier = 3.0

    override fun scoreEdge(ctx: EdgeScoringContext): Double {
        val edge = ctx.edge
        val hasNewWork = !ctx.alreadyInRoute && edge.uncoveredLengthM > 0.0 && edge.coveredRatio < 0.9
        val base = baseComponents(
            ctx = ctx,
            newRewardMultiplier = 3.5,
            nearCompletionBonusHigh = 1200.0,
            nearCompletionBonusMid = 500.0,
            jitterRange = 40.0,
            repetitionMultiplier = 30.0,
            partialRepetitionMultiplier = 3.0,
            uTurnMultiplier = 15.0,
            deadEndMultiplier = 10.0,
            sameStreetBonusValue = 400.0
        )
        // Only reward ring proximity for genuinely uncovered edges so visited edges drop <= 0 and trigger ring expansion/bridging
        val localRingScore = if (hasNewWork) {
            if (ctx.dStart <= ctx.localRingM) {
                (ctx.localRingM - ctx.dStart) * 8.0 + 1000.0
            } else {
                -((ctx.dStart - ctx.localRingM) * 40.0)
            }
        } else {
            -ctx.dStart * 0.5
        }
        val shortStreetBonus = if (hasNewWork) {
            (300.0 - edge.lengthM).coerceAtLeast(0.0) * 2.5
        } else 0.0
        val finishInRingBonus = if (hasNewWork && ctx.dStart <= ctx.localRingM + 100.0 && ctx.streetCurrentRatio > 0.05) {
            when {
                ctx.streetRemainingUncoveredM <= 150.0 -> 2000.0
                ctx.streetRemainingUncoveredM <= 350.0 -> 1400.0
                ctx.streetRemainingUncoveredM <= 700.0 -> 800.0
                else -> 300.0
            }
        } else 0.0
        return base + localRingScore + shortStreetBonus + finishInRingBonus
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
            jitterRange = 80.0
        )
        val detourPenalty = if (ctx.hasExplicitEnd) {
            val curDistToTarget = ctx.distToTarget[ctx.currentKey] ?: 0.0
            val localDetour = ((ctx.edge.lengthM + ctx.returnDist) - curDistToTarget).coerceAtLeast(0.0)
            val totalStartToEnd = (ctx.distToTarget[ctx.startKey] ?: 1.0).coerceAtLeast(1.0)
            val remainingBudget = (ctx.effectiveMaxBudgetM - ctx.nextDist).coerceAtLeast(0.0)
            val slackM = (remainingBudget - ctx.returnDist).coerceAtLeast(0.0)
            val slackRatio = (slackM / totalStartToEnd).coerceIn(0.0, 1.0)
            // Scale detour penalty down when generous budget slack exists so the route uses available km
            val detourScale = (1.0 - slackRatio * 0.92).coerceIn(0.08, 1.0)
            val progressRatio = (ctx.nextDist / ctx.effectiveMaxBudgetM).coerceIn(0.0, 1.0)
            val expectedRemaining = totalStartToEnd * (1.0 - progressRatio)
            val pacingPenalty = (ctx.returnDist - expectedRemaining).coerceAtLeast(0.0) * 0.35 * detourScale
            // QualityRatio from s-t AOP / ILS* (Souffriau et al. 2011; Vansteenwegen et al. 2011):
            // reward edges that yield high marginal coverage per extra detour meter when slack exists.
            val qualityRatioBonus = if (!ctx.alreadyInRoute && ctx.edge.uncoveredLengthM > 0.0 && slackRatio > 0.08) {
                (ctx.edge.uncoveredLengthM / (localDetour + 25.0)) * 220.0 * slackRatio
            } else 0.0
            localDetour * 2.2 * detourScale + pacingPenalty - qualityRatioBonus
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
    override val bridgeStartBiasMultiplier = 2.0
    protected open val distToStartPenaltyMultiplier: Double = 1.2
    protected open val newWorkCoveredThreshold: Double = 0.9

    override fun scoreEdge(ctx: EdgeScoringContext): Double {
        val hasNewWork = !ctx.alreadyInRoute && ctx.edge.uncoveredLengthM > 0.0 && ctx.edge.coveredRatio < newWorkCoveredThreshold
        val base = baseComponents(
            ctx = ctx,
            newRewardMultiplier = 1.5,
            nearCompletionBonusHigh = 900.0,
            nearCompletionBonusMid = 400.0,
            jitterRange = 40.0,
            repetitionMultiplier = 14.0
        )
        val distToStartPenalty = if (hasNewWork) ctx.dStart * distToStartPenaltyMultiplier else 0.0
        val shortStreetBonus = if (hasNewWork) {
            (300.0 - ctx.edge.lengthM).coerceAtLeast(0.0) * 2.5
        } else 0.0
        val shortRemainingStreetBonus = if (hasNewWork && ctx.edge.streetName.isNotBlank()) {
            (400.0 - ctx.streetRemainingUncoveredM).coerceAtLeast(0.0) * 5.0
        } else 0.0
        val longStreetPenalty = if (hasNewWork && ctx.edge.streetName.isNotBlank()) {
            ((ctx.streetRemainingUncoveredM) - ctx.longStreetThreshold).coerceAtLeast(0.0) * 1.8
        } else 0.0
        return base + shortStreetBonus + shortRemainingStreetBonus - distToStartPenalty - longStreetPenalty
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

internal class CompleteCityStrategy : CompleteNStreetsStrategy(modeKey = "complete_city") {
    // Chain nearest uncovered streets globally without pulling back toward Start
    // and never terminate early before all city streets reach completion.
    override val preferCloseToStart = false
    override val bridgeStartBiasMultiplier = 0.0
    override val bridgeRepetitionMultiplier = 4.0
    override val bridgePartialCoveredMultiplier = 2.0
    override val distToStartPenaltyMultiplier = 0.0
    override val newWorkCoveredThreshold = 0.995

    override fun isGoalReached(
        currentDistM: Double,
        targetM: Double,
        hasExplicitEnd: Boolean,
        currentKey: String,
        targetKey: String?,
        bestScore: Double,
        completedStreetsCount: Int,
        requestedStreets: Int
    ): Boolean = false
}

internal class CompleteRadiusStrategy : CompleteNStreetsStrategy(modeKey = "complete_radius") {
    // Chain all uncovered streets inside the chosen radius with no km limit and no end point
    override val preferCloseToStart = true
    override val bridgeStartBiasMultiplier = 0.0
    override val bridgeRepetitionMultiplier = 4.0
    override val bridgePartialCoveredMultiplier = 2.0
}

internal object RouteModeStrategies {
    private val strategies: Map<String, RouteModeStrategy> = listOf(
        CompleteStreetsStrategy(),
        MinRepeatStrategy(),
        FillLocalAreaStrategy(),
        PointToPointStrategy(),
        CompleteNStreetsStrategy(),
        CompleteCityStrategy(),
        CompleteRadiusStrategy()
    ).associateBy { it.modeKey }

    fun resolve(mode: String): RouteModeStrategy =
        strategies[mode.trim().lowercase()] ?: strategies.getValue("complete")
}
