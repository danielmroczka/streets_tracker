# LEARNING_DART.md — Dart & Flutter Guide for This Project

This file serves as a living study guide for learning **Dart** and **Flutter** while building the Streets Tracker mobile app.

## 1. Why Dart + Flutter?

- **Single codebase** for Android and iOS with native-compiled performance.
- **Sound Null Safety** (`String` vs `String?`) eliminates entire classes of runtime null-pointer errors—similar to Kotlin's nullability model.
- **Strong async primitives** (`Future`, `Stream`, `async`/`await`) ideal for GPS location streams and REST API calls.

## 2. Key Dart Concepts Used in Streets Tracker

| Concept | Where It Appears in This App |
| :--- | :--- |
| `Future<T>` & `async/await` | Fetching street coverage and route plans from the local Spring Boot backend. |
| `Stream<Position>` | Listening to continuous live GPS updates from the device. |
| `sealed class` / `enum` | Modeling street status (`covered`, `partial`, `uncovered`) and loading states. |
| `freezed` / `json_serializable` | Immutable data classes for API DTOs (Street, Segment, RoutePlan). |
| `Isolate` | Offloading heavy polyline decoding or map-tile processing off the UI thread. |
| `LayoutBuilder` & adaptive nav | Switching between `NavigationRail` (desktop `>= 840px`) and `NavigationBar` + bottom sheet (mobile) and 2-column vs 1-column card layouts. |
| `ValueNotifier` / `ValueListenable` | Sharing a single backend-health signal between `HomeShell` and `BackendStatusBanner` to avoid duplicate `/health` timers. |
| `WidgetsBinding.addPostFrameCallback` | Deferring pagination calls (`_loadMoreActivities()`) out of `ListView.builder`'s `itemBuilder` to avoid `setState()` during build. |
| Controller `dispose()` lifecycle | Disposing every `MapController`, `TextEditingController`, `Timer`, and `ValueNotifier` in `State.dispose()` to prevent listener and memory leaks. |

## 3. Learning Rules for AI Agents

When generating Dart/Flutter code in this repo:
1. Prefer **immutable** models and `final` variables.
2. Use **pattern matching** (Dart 3+) where it improves readability.
3. Add brief, educational comments explaining *why* a Dart-specific idiom is used.
4. Suggest small, hands-on exercises or refactors when introducing a new concept.
