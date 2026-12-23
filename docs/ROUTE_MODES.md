# Route Optimization Modes

This guide explains how every route mode in **Routes** (`RouteOptimizerService.kt`) works under the hood, with visual diagrams and practical examples.

---

## Quick Comparison

| Mode ID | UI Label | Distance Limit | City / Radius Scope | Primary Goal |
| --- | --- | --- | --- | --- |
| `complete` | Complete streets | `targetKm` | Nearby search radius | Finish partially covered and almost-completed streets |
| `nearest` | Nearest first | `targetKm` | Nearby search radius | Complete streets closest to Start, expanding outward |
| `max_new` | Max new coverage | `targetKm` | Nearby search radius | Maximize newly covered meters per km walked |
| `complete_n` | Complete N streets | None (stops at `N`) | Expanding search radius | Complete at least `N` streets while minimizing repeats |
| `complete_radius` | Complete radius | None | Circle around Start (`100–5000 m`) | Close all remaining streets inside the selected circle |
| `complete_city` | Complete city (Beta) | None | Strict `city_id` boundary | Close all remaining streets inside the Start point's city |
| `city_border` | City border (Beta) | None | Exterior ring of `city_id` | Walk around the city perimeter using real streets & bridges |

---

## Shared Optimization Pipeline

```mermaid
flowchart TD
    A["Start (lat, lon) + Mode + Options"] --> B{"Mode == city_border?"}
    B -- Yes --> C["Extract city ST_ExteriorRing"]
    C --> D["Sample ~48 boundary waypoints"]
    D --> E["Snap waypoints to nearest road nodes"]
    E --> F["Chain with shortestPathEdges (uses real bridges)"]
    F --> G["buildResult (exact street completion + breakdown)"]

    B -- No --> H["loadSegmentsNear (with city_id filter for complete_city)"]
    H --> I{"Mode == complete_radius?"}
    I -- Yes --> J["Mark segments outside circle (+25m/+50m, >=50% pts) as covered=1.0"]
    I -- No --> K["Keep all loaded segments"]
    J --> L["buildGraph (nodes & adjacency)"]
    K --> L
    L --> M["Greedy step loop using mode Strategy"]
    M --> N{"Stuck / bestScore <= 0?"}
    N -- Yes --> O["shortestPathToNearestUncovered + append target edge"]
    O --> M
    N -- No --> P{"Goal reached?"}
    P -- No --> M
    P -- Yes --> Q["Optional return path to explicit End"]
    Q --> G
```

---

## 1. `complete` — Complete Streets
Prioritizes finishing **already-started streets** (`0 < coveredRatio < 1.0`) so you turn yellow/orange partially walked streets into 100% completed green streets.

- **Best for:** Everyday walks in a neighborhood where many streets are already at 60–95%.
- **Stopping rule:** Reaches `targetKm` (or returns to explicit End if set).

```mermaid
flowchart LR
    S["Start"] --> P1["Partial street A (80%)"]
    P1 --> P2["Partial street B (65%)"]
    P2 --> N1["New street C (0%)"]
    N1 --> E["Goal: targetKm"]
```

---

## 2. `nearest` — Nearest First
Strongly biases toward streets **closest to the Start point**, expanding outward like a ripple while minimizing unnecessary jumps away from Start.

- **Best for:** Clearing out your immediate home neighborhood street by street.
- **Stopping rule:** Reaches `targetKm` (or explicit End).

```mermaid
flowchart LR
    S["Start"] --> R1["Ring 1 (0–200m)"]
    R1 --> R2["Ring 2 (200–400m)"]
    R2 --> R3["Ring 3 (400–600m)"]
```

---

## 3. `max_new` — Max New Coverage
Optimizes for the **highest ratio of new uncovered meters per km walked**, preferring long unwalked streets and avoiding repetitions and dead-ends whenever possible.

- **Best for:** Exploring fresh districts and maximizing total new km.
- **Stopping rule:** Reaches `targetKm` (or explicit End).

---

## 4. `complete_n` — Complete N Streets
Ignores the `targetKm` cap and keeps going until at least **`N` distinct streets** are completed. When the current neighborhood runs out of adjacent uncovered streets, it computes a **bridge path** across already-walked streets and immediately walks the target uncovered edge (preventing ping-pong loops).

```mermaid
flowchart LR
    S["Start"] --> C1["West Cluster (3 streets)"]
    C1 -- "Bridge (already walked)" --> C2["East Cluster (2 streets)"]
    C2 --> D["Done: N=5 completed"]
```

---

## 5. `complete_radius` — Complete Radius
Lets you define a circle (`100 m – 5000 m`) around Start using either the **Slider**, the **Radius input**, or the **draggable resize handle on the map**.

### Inclusion Rule
A segment is treated as an active target (not a connector) when:
- **Any point** touches the circle (`radius + 25 m` grace), **AND**
- **At least 50% of its points** lie inside `radius + 50 m`.
- Streets with `coveredRatio < 0.99` are counted as incomplete targets.

```mermaid
flowchart TD
    A["Segment from PostGIS"] --> B{"Any point <= radius + 25m?"}
    B -- No --> X["Connector only (coveredRatio = 1.0)"]
    B -- Yes --> C{">= 50% points <= radius + 50m?"}
    C -- No --> X
    C -- Yes --> T["Active target inside circle"]
```

- **Best for:** Wiping out every remaining street in a specific radius in one or more walks.
- **Tip:** When `Complete radius` is active, the unused `km` distance input & slider are hidden automatically.

---

## 6. `complete_city` — Complete City (Beta)
Resolves the `city_id` from the selected Start point and strictly filters `loadSegmentsNear` with `AND s.city_id = ?`. This guarantees the route stays inside the city (e.g., Kraków) and does **not** leak into neighboring municipalities (e.g., Skawina).

- **Completion threshold:** Counts streets with `covered_ratio < 0.99`.
- **Best for:** Seeing the full remaining street plan for a smaller town or borough.

---

## 7. `city_border` — City Border (Beta)
Designs a closed perimeter loop around the Start point's city:
1. Extracts the city's exterior boundary ring (`ST_ExteriorRing`).
2. Rotates the ring to start at the vertex **closest to your Start point**.
3. Samples ~48 waypoints along the border.
4. Snaps each waypoint to the **nearest walkable road node** in the city's street graph.
5. Connects consecutive nodes via `shortestPathEdges(...)` — so rivers are crossed via **real bridges** instead of straight lines across water.
6. Computes exact `completedStreets` and `progressedStreets` via `buildResult(...)` using `graphStreetTotalM` and `graphStreetPreCoveredM`.

```mermaid
flowchart LR
    B1["City Boundary Ring"] --> B2["Rotate to closest vertex near Start"]
    B2 --> B3["Sample ~48 waypoints"]
    B3 --> B4["Snap to real road nodes"]
    B4 --> B5["Route via shortestPathEdges (bridges!)"]
    B5 --> B6["Closed loop + completion stats"]
```

---

## Bridge & Anti-Ping-Pong Fix
In `complete_n`, `complete_radius`, and `complete_city`, when no adjacent uncovered edge scores `> 0.0`, `shortestPathToNearestUncovered(...)` returns:
- the shortest bridge path to node `u`, **plus**
- the best uncovered edge starting at `u` (`uncoveredEdges.maxByOrNull { it.uncoveredLengthM }`).

This guarantees every bridge crossing actually consumes new uncovered distance and prevents ping-ponging between clusters.

---

## Automated Tests
All 7 modes are verified by deterministic tests in:
- `backend/src/test/kotlin/com/streetstracker/routing/RouteOptimizerModesGoalTest.kt`
