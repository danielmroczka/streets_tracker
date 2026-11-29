# HISTORY.md — Requirements & Architecture Changelog

All changes to requirements, scope, or architecture are recorded here chronologically.

---

## 2026-11-29 — Initial Project Specification
- **Origin:** Initial user prompt defining the Streets Tracker application.
- **Key Decisions:**
  - **Domain:** Multi-city walked-street tracking from Strava GPX activities (~6,000 local files initially, Strava API in later phases).
  - **Backend:** Local-first JVM (Kotlin/Java) + Spring Boot + Gradle (Groovy DSL), GraalVM-ready.
  - **Database:** Local PostgreSQL + PostGIS with geometry simplification for disk-optimal storage.
  - **Mobile:** Dart + Flutter app for live GPS street status, segment-level remaining distance, nearby street coverage, and optimal route planning (maximize new coverage, minimize time/repetition, configurable km and start/end points).
  - **Collaboration & Learning:** All repository files in English; automatic doc/history updates on requirement changes; `LEARNING_DART.md` added to support learning Dart/Flutter.
