# AGENTS.md — AI Collaboration & Engineering Rules

This repository is designed as a **model project for human–AI software collaboration** and as a **practical vehicle for learning Dart/Flutter**.

## 1. Core Principles

1. **All repository files, code, UI text, comments, and documentation MUST be written in English.**
   - Unless the user explicitly requests otherwise, always use English exclusively for all repository artifacts regardless of the prompt language.
   - The user may prompt in Polish or English; always respond in the user's language, but keep all committed artifacts in English.
2. **Automatic Documentation Synchronization (Mandatory):**
   - After **every significant prompt** that changes features, behavior, architecture, or configuration, **automatically update** `SPEC.md`, `ARCHITECTURE.md`, `PLAN.md`, and `README.md` as needed.
   - **Always append** a dated entry to `HISTORY.md` summarizing what changed and why.
3. **Local-First & Storage-Conscious:**
   - The backend and storage must run locally without mandatory cloud dependencies.
   - Design data models and file/DB storage to handle ~6,000+ GPX activities (~millions of trackpoints) efficiently on disk.
4. **Dart Learning Mode:**
   - When writing or modifying Dart/Flutter code, explain idiomatic Dart patterns, null-safety, async/streams, and state management choices clearly.
   - Reference and update `LEARNING_DART.md` when introducing new Dart concepts.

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

## 4. Suggested Additional Files (As Project Grows)

- `backend/` — Spring Boot Gradle project
- `mobile/` — Flutter project
- `docs/adr/` — Architecture Decision Records for major technical choices
- `.editorconfig` — Consistent formatting across JVM and Dart
- `docker-compose.yml` — Local PostgreSQL + PostGIS + optional pgAdmin/Valhalla/OSRM
