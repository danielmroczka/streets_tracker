# Docker Image Build, Push & Pull via GHCR

This guide describes how to build `backend` and `frontend` Docker images on a fast workstation, publish them to **GitHub Container Registry (GHCR)**, and run them on a low-resource remote server without compiling on the server.

## Overview

- **Workstation (`build & push`):** Compiles Kotlin/Spring Boot (`backend/Dockerfile`) and Flutter Web (`mobile/Dockerfile`) and pushes images to `ghcr.io/danielmroczka/...`.
- **Remote Server (`pull & up`):** Uses `docker-compose.override.yml` to pull prebuilt images and start `postgres`, `backend`, and `frontend` in seconds.

| Service | Image |
|---|---|
| `backend` | `ghcr.io/danielmroczka/streets-tracker-backend:latest` |
| `frontend` | `ghcr.io/danielmroczka/streets-tracker-frontend:latest` |

## 1. Create a GitHub Personal Access Token (PAT)

On GitHub:
1. Open **Settings → Developer settings → Personal access tokens → Tokens (classic)**.
2. Click **Generate new token (classic)**.
3. Select scopes:
   - `write:packages` (for pushing from the fast workstation; includes `read:packages`)
   - `read:packages` (sufficient for pulling on the remote server)

## 2. Build & Push from the Fast Workstation

Make sure you have the latest repository changes:

```bash
git pull origin dev
chmod +x scripts/build_and_push_ghcr.sh
```

Run the build-and-push script (works with both **Docker** and **podman-docker** — no `buildx create/use` required):

```bash
# Default: linux/amd64, tag=latest, API_URL=/api/v1 (uses existing docker login)
./scripts/build_and_push_ghcr.sh

# Pass token inline (first time or when session expired)
GHCR_TOKEN="<YOUR_TOKEN>" ./scripts/build_and_push_ghcr.sh

# Build for ARM64 remote server (e.g. Oracle Cloud / Raspberry Pi)
PLATFORM="linux/arm64" ./scripts/build_and_push_ghcr.sh

# Publish a versioned tag
TAG="v0.9.1" ./scripts/build_and_push_ghcr.sh
```

## 3. Locate Images on GitHub

After the first successful push, the images appear under:
- **Profile Packages:** `https://github.com/danielmroczka?tab=packages`
- **Repository Sidebar:** Right-hand **Packages** section of `streets_tracker` (if not listed yet, open each package and click **Connect repository → `streets_tracker`**).

New packages in GHCR are **private by default**. To allow unauthenticated pulls on the remote server, open each package → **Package settings → Change visibility → Public**.

## 4. Pull & Deploy on the Remote Server

`docker-compose.override.yml` points `backend` and `frontend` to the GHCR images:

```yaml
services:
  backend:
    image: ghcr.io/danielmroczka/streets-tracker-backend:latest
  frontend:
    image: ghcr.io/danielmroczka/streets-tracker-frontend:latest
```

### If packages are private (one-time login)

```bash
echo "<YOUR_TOKEN>" | docker login ghcr.io -u danielmroczka --password-stdin
```

### Pull and start services

```bash
git pull origin dev
docker compose pull backend frontend
docker compose up -d postgres backend frontend
```

## 5. Enable HTTPS via Tailscale Serve (Required for Browser GPS)

Browsers block `navigator.geolocation` (GPS) on non-HTTPS origins other than `localhost` / `127.0.0.1`. If you access the remote frontend over plain `http://inspiron:3000`, the browser will deny location access.

Using **Tailscale Serve**, you get a valid HTTPS certificate for your tailnet domain without configuring Nginx/Caddy certificates manually:

```bash
# Expose local port 3000 over HTTPS (runs persistently in the background)
tailscale serve --bg http://localhost:3000

# Check the assigned HTTPS URL (e.g. https://<host>.<tailnet>.ts.net/)
tailscale serve status

# Disable when no longer needed
tailscale serve --https=443 off
```

Notes:
- Because the frontend container uses `API_URL=/api/v1` (proxied through `nginx.conf`), API calls automatically stay on HTTPS with no mixed-content errors.
- Public TLS certificates issued by Tailscale are bound to the full `*.ts.net` hostname (e.g. `https://inspiron.tail48f56d.ts.net/`), not the short hostname (`https://inspiron:3000`).
- You can optionally expose port `3000` specifically with `tailscale serve --bg --https=3000 http://localhost:3000`, which gives `https://<host>.<tailnet>.ts.net:3000`.

## Troubleshooting

- **`error from registry: denied`:** Packages are private and the server is not logged in. Log in with a PAT that has `read:packages`, or change package visibility to **Public** on GitHub.
- **`unrecognized command 'podman buildx use'`:** Pull the latest `scripts/build_and_push_ghcr.sh` (which uses plain `docker build` + `docker push` without `buildx`).
- **Architecture mismatch (`exec format error`):** Rebuild on the workstation with the target server's platform (`PLATFORM="linux/arm64"` or `PLATFORM="linux/amd64"`).
- **HTTPS / GPS on remote frontend:** Browsers block `navigator.geolocation` on non-HTTPS origins other than `localhost`. Use Tailscale Serve (`tailscale serve --bg http://localhost:3000`) to serve the frontend over HTTPS.
