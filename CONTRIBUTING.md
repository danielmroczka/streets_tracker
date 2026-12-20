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

## 3. Running Automated Tests & Verification

### Full Suite (Backend + Frontend)
- **Windows (PowerShell):**
  ```powershell
  .\scripts\verify.ps1
  ```
- **Linux / macOS:**
  ```bash
  (cd backend && ./gradlew test --no-daemon) && (cd mobile && flutter analyze && flutter test)
  ```

### Backend Tests (Kotlin / Spring Boot / JUnit 5)
Run from the `backend/` directory:
- **All tests:**
  - Windows: `.\gradlew.bat test --no-build-cache --no-daemon --console=plain`
  - Linux / macOS: `./gradlew test --no-build-cache --no-daemon --console=plain`
- **Single test class (e.g., `AdminControllerTest` or `RouteModesStressTest`):**
  ```bash
  ./gradlew test --tests com.streetstracker.api.AdminControllerTest --no-build-cache --no-daemon
  ./gradlew test --tests com.streetstracker.routing.RouteModesStressTest --no-build-cache --no-daemon
  ```
- **Troubleshooting stale AOT test sources or Kotlin daemon contention:**
  - Passing `--no-build-cache --no-daemon` avoids multiple Kotlin daemon session warnings.
  - If `:compileAotTestJava` fails due to stale generated sources, rerun with `./gradlew clean test --no-build-cache --no-daemon`.
- **HTML report:** `backend/build/reports/tests/test/index.html`

### Frontend Tests & Static Analysis (Flutter / Dart)
Run from the `mobile/` directory:
```bash
flutter pub get
flutter analyze
flutter test
```
- **Single test file:**
  ```bash
  flutter test test/new_features_test.dart
  ```

### Automated Checks (Pre-commit & CI)
- **Local `pre-commit` hook:** Runs backend tests and frontend `flutter test` automatically before each commit.
- **GitHub Actions CI (`.github/workflows/ci.yml`):** Runs on every push and pull request to `main` and `dev`, executing `./gradlew test --no-daemon` for `backend/` and `flutter pub get`, `flutter analyze`, and `flutter test` for `mobile/`.
