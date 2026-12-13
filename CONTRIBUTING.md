# Contributing & Deployment Guide

## 1. Running the Backend on a Remote Linux Server

1. **Clone via SSH** (requires your SSH key in `~/.ssh/id_ed25519`):
   ```bash
   git clone git@github.com:danielmroczka/streets_tracker.git
   cd streets_tracker && git checkout dev
   ```

2. **Start PostgreSQL + PostGIS (and optional Valhalla) via Docker / Podman:**
   - If using rootless Podman on Linux, enable the socket once:
     ```bash
     systemctl --user enable --now podman.socket
     sudo loginctl enable-linger $USER
     ```
   - Start containers:
     ```bash
     docker compose up -d
     ```

3. **Build and run the Spring Boot backend:**
   ```bash
   cd backend
   gradle bootJar
   java -jar build/libs/streets-tracker-0.1.2-SNAPSHOT.jar
   ```
   - Ensure port `8080` is open on your firewall (`sudo ufw allow 8080/tcp`).
   - Open `http://<SERVER_IP>:8080/` in a browser to access **Swagger UI**.

## 2. Running the Local Frontend Against the Remote Backend

From your local machine, pass the remote backend URL via `--dart-define`:

```bash
cd mobile
flutter run -d web-server --web-port=5555 --dart-define=API_URL=http://<SERVER_IP>:8080/api/v1
```

Then open **http://localhost:5555** in your browser.

## 3. Running Tests & Verification

- **Windows:** `.\scripts\verify.ps1`
- **Linux / macOS:**
  ```bash
  (cd backend && gradle test) && (cd mobile && flutter analyze && flutter test)
  ```
