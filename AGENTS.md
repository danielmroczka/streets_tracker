# AGENTS.md — AI Collaboration & Engineering Rules

This repository is designed as a **model project for human–AI software collaboration** and as a **practical vehicle for learning Dart/Flutter**.

## 1. Core Principles

1. **All repository files, code, UI text, comments, and documentation MUST be written in English.**
   - Unless the user explicitly requests otherwise, always use English exclusively for all repository artifacts regardless of the prompt language.
   - The user may prompt in Polish or English; always respond in the user's language, but keep all committed artifacts in English.
2. **Automatic Documentation Synchronization (Mandatory):**
   - After **every significant prompt** that changes features, behavior, architecture, deployment, or configuration, **automatically update** `SPEC.md`, `ARCHITECTURE.md`, `PLAN.md`, `README.md`, and `RUNBOOK.md` as needed.
   - **Always append** a dated entry to `HISTORY.md` summarizing what changed and why.
3. **Local-First & Storage-Conscious:**
   - The backend and storage must run locally without mandatory cloud dependencies.
   - Design data models and file/DB storage to handle ~6,000+ GPX activities (~millions of trackpoints) efficiently on disk.
4. **Dart Learning Mode:**
   - When writing or modifying Dart/Flutter code, explain idiomatic Dart patterns, null-safety, async/streams, and state management choices clearly.
   - Reference and update `LEARNING_DART.md` when introducing new Dart concepts.
5. **OS-Universal with Linux/Bash as Default:**
   - Keep code, paths, Docker Compose setups, and build tooling cross-platform across Linux, macOS, and Windows.
   - Write and present shell scripts in **bash** first, treating **Linux** as the default target environment for the backend, database, Docker/Podman, and Valhalla.

## 2. Repository Conventions

- **Backend:**
  - Language: Kotlin (or Java 21+) on JVM, targeting GraalVM Native Image compatibility where practical (avoid heavy reflection/dynamic proxies).
  - Build tool: Gradle with **Groovy DSL** (`build.gradle`, `settings.gradle`).
  - Framework: Spring Boot.
- **Mobile:**
  - Language: Dart (latest stable, sound null safety).
  - Framework: Flutter.
- **Database:**
  - PostgreSQL + PostGIS (local instance or local Docker container with persistent volume).

## 3. Agent Workflow

Before implementing a feature:
1. Read `SPEC.md` and `ARCHITECTURE.md` to ensure alignment.
2. Check `PLAN.md` for the current phase and acceptance criteria.
3. Implement in small, verifiable increments with unit/integration tests.
4. **Always add or update unit/integration tests after every new feature or behavior change**, and verify they pass.
5. Update `HISTORY.md` if any requirement or design decision evolved.

## 4. Code Generation Invariants
- Follow existing project conventions, naming, and folder structure before introducing new abstractions.
- Do not invent dependencies or change public contracts unless requested in the task specification.
- Every non-trivial change must include or update automated tests and pass the project test and lint commands.

#### Kotlin Engineering & Clean Code Rules

##### Core Principles & Clean Code
- Prefer immutability by default: use `val` over `var`, immutable collections (`List`, `Set`, `Map`), and `data class` or `@JvmInline value class` for domain concepts.
- Enforce strict null-safety: never use `!!` in production code; model absence with nullable types, `requireNotNull`/`checkNotNull` with explicit context, or typed domain results.
- Keep functions small, cohesive, and single-purpose with shallow nesting; use early returns, `when` expressions (exhaustive), and scope functions (`let`, `run`, `also`, `apply`) only when they improve readability.
- Avoid hidden side effects in getters, constructors, or `data class` properties; isolate I/O and time/clock access behind injected interfaces.

##### Design Patterns & Architecture
- Separate pure domain logic from framework and transport concerns (HTTP clients, persistence entities, DTOs, UI state).
- Use `sealed interface` / `sealed class` with `when` for closed domain states, events, and explicit error/outcome modeling instead of throwing exceptions for expected business failures.
- Apply **Strategy** via function types or small interfaces with constructor injection rather than long `if`/`when` type-dispatch chains.
- Apply **Adapter / Mapper** functions at boundary layers (`toDomain()`, `toDto()`, `toEntity()`) so external schemas do not leak into the domain model.
- Apply **Builder / Factory** patterns only when object construction requires validation invariants or complex assembly; prefer idiomatic default/named arguments and factory functions (`companion object` or top-level functions) over over-engineered creational boilerplate.
- Inject dependencies via constructor parameters; avoid service locators and mutable global singletons.

##### Concurrency & Testing
- Use structured concurrency with Kotlin Coroutines and `Flow`; always pass or inject `CoroutineDispatcher` instances rather than hardcoding `Dispatchers.IO` or `Dispatchers.Default` inside business logic.
- Write deterministic unit tests for domain logic and use cases without real network, database, or wall-clock dependencies; cover edge cases, invalid inputs, and failure paths.

#### Flutter / Dart Engineering & Clean Code Rules

##### Core Principles & Clean Code
- Enforce sound null-safety: avoid `!` force-unwraps; use null-aware operators (`?.`, `??`), pattern matching, or early returns with local promotion.
- Prefer `final`, `const` constructors, and immutable models (with `fromJson`/`toJson` boundary mappers and `copyWith` where appropriate).
- Keep `build()` methods small, declarative, and side-effect free; extract cohesive widgets and private helper methods instead of deeply nested trees.
- Always dispose `TextEditingController`, `Timer`, `StreamController`, and `FocusNode` instances in `dispose()`, and guard `setState()` / `BuildContext` usage after `await` with `if (!mounted) return;`.

##### Design Patterns & Architecture
- Separate UI widgets from HTTP/persistence services and domain models (`models/`, `services/`, `repositories/`, `widgets/`, `pages/`).
- Use `ValueNotifier` / `ValueListenableBuilder` (or scoped state objects) for reactive cross-widget state instead of ad-hoc global callbacks.
- Reuse shared widgets and helpers (e.g., `buildOsmTileLayer()`, `EmptyStateView`) instead of duplicating configuration across pages.
- Avoid placing `Stack` or `Builder` wrappers directly inside `flutter_map` `FlutterMap.children`; keep map layers (`TileLayer`, `PolylineLayer`, `CircleLayer`, `MarkerLayer`) flat and direct.

##### Testing & Quality
- Keep `flutter analyze` clean of new errors and warnings before committing.
- Write widget tests for key user flows (including narrow mobile and wide desktop layouts) and unit tests for models, repositories, and state transitions.
- Never hardcode app version numbers, build numbers, or secrets in UI strings; read them from `app_config.dart` / `--dart-define`.

## 5. Suggested Additional Files (As Project Grows)

- `backend/` — Spring Boot Gradle project
- `mobile/` — Flutter project
- `docs/adr/` — Architecture Decision Records for major technical choices
- `.editorconfig` — Consistent formatting across JVM and Dart
- `docker-compose.yml` — Local PostgreSQL + PostGIS + optional pgAdmin/Valhalla/OSRM

## 6. Branching & Release Workflow (GitHub Flow)
- **`main`** is always deployable and represents the latest released/verified state.
- For every new feature, fix, or refactor, create a short-lived descriptive branch from `main` (e.g., `feat/<topic>`, `fix/<topic>`, `chore/<topic>`).
- Open a Pull Request into `main`; require CI checks (backend tests, `flutter analyze`, `flutter test`) and review before merging.
- Tag releases directly on `main` using semantic versioning (`vX.Y.Z`) and publish release notes on GitHub.
- Delete feature/fix branches after they are merged into `main`.
