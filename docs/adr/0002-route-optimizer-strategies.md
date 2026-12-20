# ADR 0002: Sub-Edge Graph Model and Route Optimizer Strategy Architecture

- **Status:** Accepted
- **Date:** 2026-12-20

## Context

In early iterations of `RouteOptimizerService`, routing logic lived in a single monolithic scoring block keyed by OSM `segmentId`. Long arterial segments split at intersections shared the same `segmentId`, causing partial traversals to falsely mark remaining unwalked blocks as repetitions. In addition, the six routing modes overlapped heavily on multi-segment grids (Jaccard similarity `0.69–0.75`), `point_to_point` ignored spare km budget, `complete_city` bounced back toward `Start`, and `complete` lacked street-level completion awareness.

## Decision

1. **Sub-edge identity (`GraphEdge.edgeKey`):**
   Track visited edges and coverage accounting by `segmentId:minNode:maxNode` rather than `segmentId`.
2. **Strategy pattern (`RouteModeStrategy.kt`):**
   Encapsulate each mode in its own cohesive class:
   - `CompleteStreetsStrategy` (`complete`): street-level completion bonuses (`streetCurrentRatio`, `streetRemainingUncoveredM`) to finish started multi-segment streets.
   - `MinRepeatStrategy` (`no_repeat`): fresh-edge bonus with zero near-completion bonus and strict repetition/U-turn/bridge penalties.
   - `FillLocalAreaStrategy` (`local`): concentric ring expansion from `Start` with `finishInRingBonus` applied only to genuinely uncovered edges (`hasNewWork`).
   - `PointToPointStrategy` (`point_to_point`): budget-slack-scaled detour penalty so spare km budget is used productively along the corridor.
   - `CompleteNStreetsStrategy` (`complete_n`): prioritizes nearby short incomplete streets by entire remaining street length and distance to `Start`.
   - `CompleteCityStrategy` (`complete_city`): chains nearest uncovered streets globally (`preferCloseToStart = false`, `bridgeStartBiasMultiplier = 0.0`) to minimize total wasted km.
3. **Unified edge accounting & live streaming:**
   Route Phase 0 (waypoints), Phase 1 (exploration & bridging), and Phase 2 (return to `End`) all funnel through `recordEdge(...)`, emitting live `onChunk` updates every 50 segments and checking cooperative `isCancelled`.

## Consequences

- Each mode produces distinct, predictable routes with sub-50 ms execution on 10×10 grids.
- Adding or tuning a mode stays localized to its strategy class and is covered deterministically by `RouteOptimizerServiceTest` and `RouteModesStressTest`.
