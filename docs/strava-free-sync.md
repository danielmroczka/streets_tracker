# Strava-Free Automatic Activity Sync Guide

Because Strava displays a notice that API access may become subscriber-only, Streets Tracker supports **zero-API local folder sync** using `BatchUploadWatcherService` (watches `backend/batch/upload` every 10 seconds).

## Option 1: Bulk Archive Export (One-Time History)
1. In Strava, open **Settings → My Account → Download or Delete Your Account → Request Your Archive**.
2. Drop the received `.zip` directly into **Admin → Batch Import** (or copy it to `backend/batch/upload`).
3. Streets Tracker automatically extracts `.gpx`, `.tcx`, `.fit`, and `.gz` files, assigns Strava-style names (`Morning Walk`, `Afternoon Hike`, etc.) when missing, and skips duplicates by file hash or `started_at ±2s`.

## Option 2: Android (`Health Sync` / `SyncMyTracks` + `Syncthing`)
1. Configure **Health Sync** or **SyncMyTracks** to export new walks/runs/hikes as `.gpx` or `.fit` to a phone folder (e.g. `Documents/StreetsUpload`).
2. Pair that folder with `backend/batch/upload` on your backend host via **Syncthing** (local LAN or encrypted P2P, no cloud required).

## Option 3: iOS (`RunGap` + `iCloud Drive` / `WebDAV`)
1. Export new activities from **RunGap** to a folder synced with your backend host (WebDAV, Syncthing, or local share).
2. Drop files into `backend/batch/upload` — the watcher imports them within 10 seconds and triggers incremental coverage recalculation automatically.
