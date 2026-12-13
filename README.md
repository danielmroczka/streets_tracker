# Streets Tracker

A local-first application for tracking walked streets across multiple cities using Strava GPX activity data, featuring a JVM/Spring backend and a Dart/Flutter mobile app.

## Overview

Streets Tracker ingests thousands of GPX activities (~6,000+ local files, with future Strava API sync), performs spatial map-matching against OpenStreetMap (OSM) street networks, and calculates exact street-level coverage—even when GPS tracks drift or do not align perfectly with road centerlines.

The mobile companion app uses live GPS (or manual coordinates/parameters) to tell you:
- Whether you have already walked the street you are currently on.
- Which specific segments are covered and how much remains.
- Coverage status of nearby streets.
- Optimal walking routes that maximize new street coverage while minimizing time, distance, and repetition.

## Tech Stack

- **Backend:** JVM (Kotlin / Java, GraalVM-ready), Spring Boot, Gradle (Groovy DSL)
- **Database & Spatial Engine:** PostgreSQL + PostGIS (local, with compressed/optimized geometry storage)
- **Map Data:** OpenStreetMap (OSM) extracts (e.g., via Geofabrik `.osm.pbf`)
- **Mobile App:** Dart + Flutter
- **AI Collaboration:** Structured documentation (`AGENTS.md`, `SPEC.md`, `ARCHITECTURE.md`, `PLAN.md`, `HISTORY.md`, `LEARNING_DART.md`)

## Documentation Index

| File | Purpose |
| :--- | :--- |
| [AGENTS.md](AGENTS.md) | Instructions, conventions, and workflows for AI coding agents. |
| [SPEC.md](SPEC.md) | Product requirements, functional scope, and non-functional constraints. |
| [ARCHITECTURE.md](ARCHITECTURE.md) | System design, database schema strategy, map-matching, and routing architecture. |
| [PLAN.md](PLAN.md) | Phased implementation roadmap and milestones. |
| [HISTORY.md](HISTORY.md) | Chronological log of requirement changes and architectural decisions. |
| [LEARNING_DART.md](LEARNING_DART.md) | Dart & Flutter learning guide tailored to this project. |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Remote Linux backend deployment, local Flutter Web setup, and test commands. |
| [RUNBOOK.md](RUNBOOK.md) | Local/server operations guide (Docker, bootJar, Flutter Web/PWA, Android APK). |
| [ADR 0001](docs/adr/0001-local-first-postgis-and-event-driven-coverage.md) | Architecture Decision Record: PostGIS, event-driven pipeline, and self-hosted updates. |

## Getting Started

See [RUNBOOK.md](RUNBOOK.md) for starting PostgreSQL + PostGIS (`docker compose up -d`), running the Spring Boot backend (`bootJar`), building Flutter Web / PWA, and publishing the self-hosted Android APK (`./scripts/build_android_apk.sh`).

## Optional Host Dependencies

- **`osmium-tool`** (Linux: `sudo apt install osmium-tool`) — Optional CLI required only if you want to use the **Geofabrik PBF Manager** in Admin to extract city streets locally from downloaded `.osm.pbf` country files instead of querying Overpass API.
