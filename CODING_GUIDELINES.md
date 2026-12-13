# Coding Guidelines — Kotlin & Dart

This document summarizes practical best practices for writing clean, maintainable, and idiomatic code in **Kotlin** (backend) and **Dart / Flutter** (mobile & web) in the Streets Tracker repository.

---

## 1. Kotlin (Spring Boot / JVM)

### Idiomatic Kotlin & Null Safety
- **Prefer `val` over `var`** and immutable collections (`listOf`, `mapOf`, `setOf`) by default.
- **Avoid `!!` (not-null assertion).** Use safe calls (`?.`), Elvis operator (`?:`), `requireNotNull(...)`, or smart casts.
- **Use `data class`** for DTOs and value objects, with default values for backward-compatible JSON deserialization.
- **Use `when` expressions** instead of long `if / else if` chains, and keep them exhaustive where possible.

### Spring Boot & Architecture
- **Constructor injection only** (no `@Autowired` field injection).
- **Keep controllers thin**: validate/bind HTTP parameters and delegate business logic to `@Service` classes.
- **GraalVM Native Image friendliness**: avoid heavy reflection, dynamic proxies, or runtime bytecode generation.
- **Configuration**: avoid magic numbers in services; expose tunable operational limits via `RuntimeConfigService` or `application.yml`.

### Database & PostGIS (`JdbcTemplate`)
- **Always use parameterized queries** (`?` placeholders) — never concatenate user input into SQL.
- **Use spatial indexes (GiST)** for geometry queries (`ST_DWithin`, `ST_Intersects`, `<->` KNN ordering) and keep `LIMIT` bounds on large tables (`street_segments`).
- **Avoid N+1 queries** in list endpoints; prefer single queries or CTEs.

### Concurrency & Caching
- **Thread safety**: use `ConcurrentHashMap`, `AtomicInteger`, `AtomicReference`, or `synchronized` blocks for shared mutable state.
- **Multi-user readiness**: key user-specific caches by `userId`, and invalidate caches via Spring domain events (`@EventListener`).
- **Bounded caches**: cap in-memory caches (size limit or TTL) to prevent unbounded memory growth.

### Testing
- Write unit tests for pure logic (`RouteOptimizerServiceTest`, `FitParserTest`, `GpxParserTest`) without requiring a live database.
- Test edge cases (empty inputs, invalid coordinates, boundary values, regression scenarios).

---

## 2. Dart / Flutter (Mobile & Web)

### Idiomatic Dart & Null Safety
- **Sound null safety**: avoid `!` unless guaranteed non-null; prefer `?.`, `??`, and local `final` variables for promotion.
- **Prefer `final` and `const`**: use `const` constructors and widgets wherever possible to reduce unnecessary rebuilds.
- **Use Dart 3 records** (e.g., `({String label, double lat, double lon})`) for lightweight internal tuples instead of ad-hoc classes.
- **Type safety**: avoid `dynamic` outside JSON decoding; parse JSON into strongly typed model classes (`fromJson`).

### Flutter UI & State Management
- **Guard `setState` after `await`**: always check `if (!mounted) return;` before calling `setState` or using `BuildContext` after an async gap.
- **Dispose controllers and timers**: cancel `Timer`s, unregister listeners, and dispose `TextEditingController` / `MapController` in `dispose()`.
- **Responsive layouts**: use `LayoutBuilder` / `MediaQuery.sizeOf(context)` so screens adapt cleanly between mobile (`< 840px`) and desktop/web (`>= 840px`).
- **Progressive & non-blocking UX**: show the map/shell immediately, stream or paginate large datasets (`offset` / `limit`), and display clear loading indicators.

### Networking & Platform Compatibility
- **Always set timeouts** on HTTP requests where appropriate and handle non-200 responses gracefully.
- **Web vs. Mobile**: use conditional imports (`stub` vs. `web`) for browser-only APIs (`dart:js_interop`), keeping `flutter test` runnable on VM.
- **Keep `flutter analyze` clean**: zero errors, zero warnings, zero unused imports/fields.

### Testing
- Run `flutter analyze` and `flutter test` before every commit.
- Cover JSON model parsing, state helpers, and widget rendering (`StreetCheckPage`, `RoutePlannerPage`, `AdminPage`).
