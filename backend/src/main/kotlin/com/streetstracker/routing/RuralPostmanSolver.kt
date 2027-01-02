package com.streetstracker.routing

import java.util.PriorityQueue
import kotlin.math.min

/**
 * Frederickson (1979) / Edmonds-Johnson (1973) inspired solver for the undirected
 * Rural Postman Problem (RPP), producing low-deadhead Eulerian trails over required
 * street edges using ONLY real walkable graph edges:
 *
 * 1. Extract required-edge connected components reachable from `startKey`.
 * 2. Connect disconnected required components via a Kruskal MST over shortest-path distances.
 * 3. Balance odd-degree vertices via greedy min-weight matching improved with 2-opt pair swaps
 *    (keeping `startKey` and either `targetKey` or the farthest odd vertex unbalanced for
 *    open trails so we avoid a wasted cross-city return leg).
 * 4. Extract an Eulerian trail in O(|E|) with Hierholzer's algorithm, preferring street-name
 *    continuity and avoiding immediate U-turns (Winter 2002).
 */
internal object RuralPostmanSolver {

    private class UnionFind {
        private val parent = HashMap<String, String>()

        fun add(x: String) {
            parent.putIfAbsent(x, x)
        }

        fun find(x: String): String {
            var root = x
            while (parent[root] != root) {
                root = parent[root] ?: return x
            }
            var cur = x
            while (parent[cur] != root) {
                val next = parent[cur] ?: break
                parent[cur] = root
                cur = next
            }
            return root
        }

        fun union(a: String, b: String): Boolean {
            val ra = find(a)
            val rb = find(b)
            if (ra == rb) return false
            parent[rb] = ra
            return true
        }
    }

    private data class ShortestPathInfo(
        val dist: Double,
        val path: List<GraphEdge>
    )

    private data class MultiEdge(
        val edge: GraphEdge,
        var used: Boolean = false
    )

    fun solve(
        adjacency: Map<String, List<GraphEdge>>,
        startKey: String,
        targetKey: String?,
        requiredEdgeKeys: Set<String>,
        isCancelled: (() -> Boolean)? = null
    ): List<GraphEdge> {
        if (requiredEdgeKeys.isEmpty() || startKey !in adjacency) return emptyList()

        // 1. Collect walkable component reachable from startKey via BFS
        val reachableNodes = HashSet<String>()
        val queue = ArrayDeque<String>()
        reachableNodes.add(startKey)
        queue.add(startKey)
        while (queue.isNotEmpty()) {
            val u = queue.removeFirst()
            for (e in adjacency[u].orEmpty()) {
                if (reachableNodes.add(e.to)) {
                    queue.add(e.to)
                }
            }
        }

        // Collect unique undirected required edges inside the reachable component
        val seenReqKeys = HashSet<String>()
        val requiredEdges = ArrayList<GraphEdge>()
        val uf = UnionFind()
        uf.add(startKey)
        val hasExplicitTarget = targetKey != null && targetKey != startKey && targetKey in reachableNodes
        if (hasExplicitTarget) uf.add(targetKey)

        for (u in reachableNodes) {
            for (e in adjacency[u].orEmpty()) {
                if (e.edgeKey in requiredEdgeKeys && seenReqKeys.add(e.edgeKey)) {
                    requiredEdges.add(e)
                    uf.add(e.from)
                    uf.add(e.to)
                    uf.union(e.from, e.to)
                }
            }
        }
        if (requiredEdges.isEmpty()) return emptyList()

        // Track multigraph edges (start with required edges)
        val multigraphEdges = ArrayList<GraphEdge>(requiredEdges.size * 2)
        multigraphEdges.addAll(requiredEdges)

        // 2. Connect disconnected required components using multi-source Dijkstra + Kruskal MST
        val componentNodes = LinkedHashMap<String, MutableSet<String>>()
        for (e in requiredEdges) {
            val rFrom = uf.find(e.from)
            componentNodes.getOrPut(rFrom) { LinkedHashSet() }.add(e.from)
            val rTo = uf.find(e.to)
            componentNodes.getOrPut(rTo) { LinkedHashSet() }.add(e.to)
        }
        componentNodes.getOrPut(uf.find(startKey)) { LinkedHashSet() }.add(startKey)
        if (hasExplicitTarget) {
            componentNodes.getOrPut(uf.find(targetKey)) { LinkedHashSet() }.add(targetKey)
        }

        if (componentNodes.size > 1) {
            val compOfVertex = HashMap<String, String>()
            val dist = HashMap<String, Double>()
            val owner = HashMap<String, String>()
            val prevEdge = HashMap<String, GraphEdge>()
            val pq = PriorityQueue<Triple<String, Double, String>>(compareBy { it.second })

            // Single-pass multi-source Voronoi Dijkstra over the full walkable graph
            for ((compId, verts) in componentNodes) {
                for (v in verts) {
                    compOfVertex[v] = compId
                    if (v !in dist) {
                        dist[v] = 0.0
                        owner[v] = compId
                        pq.add(Triple(v, 0.0, compId))
                    }
                }
            }

            data class FrontierEdge(val cost: Double, val c1: String, val c2: String, val u: String, val v: String, val edge: GraphEdge)

            while (pq.isNotEmpty() && isCancelled?.invoke() != true) {
                val (u, d, cu) = pq.poll()
                if (d > (dist[u] ?: Double.POSITIVE_INFINITY)) continue
                for (e in adjacency[u].orEmpty()) {
                    val v = e.to
                    val nd = d + e.lengthM
                    val dv = dist[v]
                    if (dv == null || nd < dv) {
                        dist[v] = nd
                        owner[v] = cu
                        prevEdge[v] = e
                        pq.add(Triple(v, nd, cu))
                    }
                }
            }

            // Collect cross-component edges from the final settled acyclic Voronoi forest
            val frontier = ArrayList<FrontierEdge>()
            for ((u, edges) in adjacency) {
                val cu = owner[u] ?: continue
                val du = dist[u] ?: continue
                for (e in edges) {
                    val v = e.to
                    val cv = owner[v] ?: continue
                    if (cu == cv) continue
                    val dv = dist[v] ?: continue
                    frontier.add(FrontierEdge(du + e.lengthM + dv, cu, cv, u, v, e))
                }
            }

            // Kruskal MST over cross-component frontier edges
            frontier.sortBy { it.cost }
            val compUf = UnionFind()
            for (c in componentNodes.keys) compUf.add(c)
            fun traceBack(node: String): List<GraphEdge> {
                val path = ArrayList<GraphEdge>()
                val seen = HashSet<String>()
                var cur = node
                while (seen.add(cur)) {
                    val pe = prevEdge[cur] ?: break
                    path.add(pe)
                    cur = pe.from
                }
                path.reverse()
                return path
            }

            var merged = 1
            val targetComps = componentNodes.size
            for (fe in frontier) {
                if (isCancelled?.invoke() == true || merged >= targetComps) break
                val r1 = compUf.find(fe.c1)
                val r2 = compUf.find(fe.c2)
                if (r1 == r2) continue
                compUf.union(r1, r2)
                for (e in traceBack(fe.u)) multigraphEdges.add(e)
                multigraphEdges.add(fe.edge)
                for (e in traceBack(fe.v).asReversed()) multigraphEdges.add(flipEdge(e))
                merged++
            }
        }

        // 3. Identify odd-degree vertices in the connected multigraph
        val degrees = HashMap<String, Int>()
        for (e in multigraphEdges) {
            degrees[e.from] = (degrees[e.from] ?: 0) + 1
            degrees[e.to] = (degrees[e.to] ?: 0) + 1
        }
        val oddVertices = degrees.entries
            .filter { (_, deg) -> deg % 2 != 0 }
            .map { it.key }
            .toMutableList()

        // Open trail handling: keep startKey + targetKey (or farthest odd vertex when no End given)
        // unbalanced so we avoid an unnecessary cross-city deadhead leg back to Start.
        val pathCache = HashMap<Pair<String, String>, ShortestPathInfo>()
        fun shortestPath(from: String, to: String): ShortestPathInfo? {
            if (from == to) return ShortestPathInfo(0.0, emptyList())
            val key = if (from <= to) from to to else to to from
            pathCache[key]?.let { cached ->
                if (from <= to) return cached
                return ShortestPathInfo(
                    cached.dist,
                    cached.path.asReversed().map { flipEdge(it) }
                )
            }
            val found = dijkstraSingle(adjacency, from, to) ?: return null
            val stored = if (from <= to) found else ShortestPathInfo(found.dist, found.path.asReversed().map { flipEdge(it) })
            pathCache[key] = stored
            return found
        }

        if (hasExplicitTarget) {
            // Balance odd parity assuming virtual edge (startKey, targetKey)
            if (startKey in oddVertices) oddVertices.remove(startKey) else oddVertices.add(startKey)
            if (targetKey in oddVertices) oddVertices.remove(targetKey) else oddVertices.add(targetKey)
        } else if (oddVertices.size >= 2 && startKey in oddVertices) {
            // Leave startKey and the odd vertex farthest from startKey unbalanced (open Eulerian trail)
            oddVertices.remove(startKey)
            val distFromStart = dijkstraAll(adjacency, startKey, oddVertices.toSet())
            val farthestOdd = oddVertices.maxByOrNull { distFromStart[it] ?: 0.0 }
            if (farthestOdd != null) {
                oddVertices.remove(farthestOdd)
            }
        } else if (oddVertices.size >= 2) {
            // Even-degree startKey: keep the two most distant odd vertices near startKey? Just pair all for a clean loop.
            val anchor = oddVertices.first()
            val distFromAnchor = dijkstraAll(adjacency, anchor, oddVertices.toSet())
            val farthest = oddVertices.maxByOrNull { distFromAnchor[it] ?: 0.0 }
            if (farthest != null && farthest != startKey) {
                // Keep closed loop (all even) when startKey is already even so Hierholzer starts & ends at startKey.
            }
        }

        // Pair remaining odd vertices with greedy nearest-neighbor matching + 2-opt swap refinement
        if (oddVertices.size >= 2 && isCancelled?.invoke() != true) {
            val matchedPairs = computeGreedyMatchingWith2Opt(adjacency, oddVertices, ::shortestPath, isCancelled)
            for ((u, v) in matchedPairs) {
                val sp = shortestPath(u, v) ?: continue
                for (e in sp.path) {
                    multigraphEdges.add(e)
                }
            }
        }

        // 4. Hierholzer's Eulerian trail construction in O(|E|) with street-name continuity
        return hierholzerTour(multigraphEdges, startKey)
    }

    private fun computeGreedyMatchingWith2Opt(
        adjacency: Map<String, List<GraphEdge>>,
        oddVertices: List<String>,
        shortestPath: (String, String) -> ShortestPathInfo?,
        isCancelled: (() -> Boolean)?
    ): List<Pair<String, String>> {
        val unmatched = oddVertices.toMutableSet()
        val pairs = ArrayList<Pair<String, String>>(oddVertices.size / 2)

        // Greedy nearest unmatched neighbor via early-stopping Dijkstra (fast even for 2,000+ odd nodes)
        while (unmatched.size >= 2 && isCancelled?.invoke() != true) {
            val u = unmatched.first()
            unmatched.remove(u)
            val found = findShortestPathToAny(
                adjacency = adjacency,
                sources = listOf(u),
                isTarget = { v -> v in unmatched }
            )
            val partner = found?.path?.lastOrNull()?.to ?: unmatched.first()
            unmatched.remove(partner)
            pairs.add(u to partner)
        }

        // Local 2-opt improvement on matched pairs (bounded so large cities stay sub-second)
        if (pairs.size in 2..120 && isCancelled?.invoke() != true) {
            var improved = true
            var passes = 0
            while (improved && passes < 6 && isCancelled?.invoke() != true) {
                improved = false
                passes++
                for (i in 0 until pairs.size) {
                    val (a, b) = pairs[i]
                    val dab = shortestPath(a, b)?.dist ?: continue
                    for (j in i + 1 until pairs.size) {
                        val (c, d) = pairs[j]
                        val dcd = shortestPath(c, d)?.dist ?: continue
                        val curCost = dab + dcd
                        val dac = shortestPath(a, c)?.dist ?: Double.POSITIVE_INFINITY
                        val dbd = shortestPath(b, d)?.dist ?: Double.POSITIVE_INFINITY
                        val dad = shortestPath(a, d)?.dist ?: Double.POSITIVE_INFINITY
                        val dbc = shortestPath(b, c)?.dist ?: Double.POSITIVE_INFINITY
                        if (dac + dbd + 1.0 < curCost && dac + dbd <= dad + dbc) {
                            pairs[i] = a to c
                            pairs[j] = b to d
                            improved = true
                            break
                        } else if (dad + dbc + 1.0 < curCost) {
                            pairs[i] = a to d
                            pairs[j] = b to c
                            improved = true
                            break
                        }
                    }
                    if (improved) break
                }
            }
        }
        return pairs
    }

    private fun hierholzerTour(
        multigraphEdges: List<GraphEdge>,
        startKey: String
    ): List<GraphEdge> {
        val adj = HashMap<String, MutableList<MultiEdge>>()
        for (e in multigraphEdges) {
            val me = MultiEdge(e)
            adj.getOrPut(e.from) { mutableListOf() }.add(me)
            adj.getOrPut(e.to) { mutableListOf() }.add(me)
        }

        val stack = ArrayDeque<Pair<String, GraphEdge?>>()
        val result = ArrayList<GraphEdge>(multigraphEdges.size)
        stack.addLast(startKey to null)

        while (stack.isNotEmpty()) {
            val (u, incomingEdge) = stack.last()
            val curStreetName = incomingEdge?.streetName
            val curEdgeKey = incomingEdge?.edgeKey
            val candidates = adj[u].orEmpty()
            var nextMulti: MultiEdge? = null
            var bestPriority = Int.MIN_VALUE
            for (me in candidates) {
                if (me.used) continue
                // Prefer continuing on the same street and avoid immediate U-turn (Winter 2002)
                val sameStreet = !curStreetName.isNullOrBlank() && me.edge.streetName == curStreetName
                val isUTurn = me.edge.edgeKey == curEdgeKey
                val priority = (if (sameStreet) 2 else 0) + (if (isUTurn) -3 else 1)
                if (priority > bestPriority) {
                    bestPriority = priority
                    nextMulti = me
                }
                if (priority == 3) break
            }
            if (nextMulti != null) {
                nextMulti.used = true
                val oriented = if (nextMulti.edge.from == u) nextMulti.edge else flipEdge(nextMulti.edge)
                stack.addLast(oriented.to to oriented)
            } else {
                stack.removeLast()
                if (incomingEdge != null) {
                    result.add(incomingEdge)
                }
            }
        }
        result.reverse()
        return result
    }

    private fun findShortestPathToAny(
        adjacency: Map<String, List<GraphEdge>>,
        sources: List<String>,
        isTarget: (String) -> Boolean
    ): ShortestPathInfo? {
        val dist = HashMap<String, Double>()
        val prev = HashMap<String, GraphEdge>()
        val sourceSet = sources.toHashSet()
        val pq = PriorityQueue<Pair<String, Double>>(compareBy { it.second })
        for (s in sourceSet) {
            dist[s] = 0.0
            pq.add(s to 0.0)
        }
        while (pq.isNotEmpty()) {
            val (u, d) = pq.poll()
            if (d > (dist[u] ?: Double.POSITIVE_INFINITY)) continue
            if (u !in sourceSet && isTarget(u)) {
                val path = ArrayList<GraphEdge>()
                var cur = u
                while (cur !in sourceSet) {
                    val e = prev[cur] ?: break
                    path.add(e)
                    cur = e.from
                }
                path.reverse()
                return ShortestPathInfo(d, path)
            }
            for (e in adjacency[u].orEmpty()) {
                val nd = d + e.lengthM
                if (nd < (dist[e.to] ?: Double.POSITIVE_INFINITY)) {
                    dist[e.to] = nd
                    prev[e.to] = e
                    pq.add(e.to to nd)
                }
            }
        }
        return null
    }

    private fun dijkstraSingle(
        adjacency: Map<String, List<GraphEdge>>,
        from: String,
        to: String
    ): ShortestPathInfo? = findShortestPathToAny(adjacency, listOf(from)) { it == to }

    private fun dijkstraAll(
        adjacency: Map<String, List<GraphEdge>>,
        from: String,
        targets: Set<String>
    ): Map<String, Double> {
        val dist = HashMap<String, Double>()
        val result = HashMap<String, Double>()
        val pq = PriorityQueue<Pair<String, Double>>(compareBy { it.second })
        dist[from] = 0.0
        pq.add(from to 0.0)
        while (pq.isNotEmpty()) {
            val (u, d) = pq.poll()
            if (d > (dist[u] ?: Double.POSITIVE_INFINITY)) continue
            if (u in targets) {
                result[u] = d
                if (result.size == targets.size) return result
            }
            for (e in adjacency[u].orEmpty()) {
                val nd = d + e.lengthM
                if (nd < (dist[e.to] ?: Double.POSITIVE_INFINITY)) {
                    dist[e.to] = nd
                    pq.add(e.to to nd)
                }
            }
        }
        return result
    }

    private fun flipEdge(edge: GraphEdge): GraphEdge = edge.copy(
        from = edge.to,
        to = edge.from,
        points = edge.points.asReversed()
    )
}
