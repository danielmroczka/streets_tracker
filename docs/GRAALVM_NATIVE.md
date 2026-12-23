# GraalVM Native Image (Optional)

`streets_tracker` supports **both** the standard JVM image (`backend/Dockerfile`) and an optional **GraalVM Native Image** (`backend/Dockerfile.native`) so you can use them interchangeably.

| Mode | Dockerfile | Typical Idle RAM | Startup Time | Build RAM |
| --- | --- | --- | --- | --- |
| JVM (default) | `backend/Dockerfile` | ~300–500 MB | ~3–6 s | ~1–2 GB |
| GraalVM Native | `backend/Dockerfile.native` | ~40–90 MB | < 0.2 s | ~4–6 GB |

---

## Building the Native Image

Run from the repository root:

```bash
docker build -f backend/Dockerfile.native -t streets-tracker-backend:0.9.0-native backend/
```

> **Tip:** Compiling a GraalVM native image uses ~4–6 GB of RAM and several CPU cores. Build on a workstation or CI runner rather than a low-RAM host, then transfer or push the resulting image.

---

## Running Interchangeably

### GraalVM Native
```bash
docker run -d \
  --name streets_tracker_backend \
  -p 8080:8080 \
  --memory="256m" \
  --cpus="1.0" \
  --env-file .env \
  streets-tracker-backend:0.9.0-native
```

### Standard JVM (default)
```bash
docker compose up -d --build backend
```

### Using Native Image in `docker-compose.yml`
Override the `dockerfile` without removing the JVM default:

```yaml
services:
  backend:
    build:
      context: ./backend
      dockerfile: Dockerfile.native
```

---

## Low-RAM / Low-CPU Tuning

To further minimize memory footprint or control optimization level, pass flags in `backend/build.gradle` inside `graalvmNative { binaries { main { buildArgs.add(...) } } }`:
- `--gc=serial` — lowest RAM overhead (ideal for small containers / home servers)
- `-O2` — balanced runtime CPU performance and build cost
- `-Os` — smallest binary size
- `-march=compatibility` — portable image across different x86_64 CPUs

---

## Troubleshooting

- If Jackson fails to serialize/deserialize a DTO in native mode, add `@RegisterReflectionForBinding(YourDto::class)` or register a `RuntimeHintsRegistrar`.
- Keep the standard JVM `backend/Dockerfile` as the fast local-development fallback whenever you iterate rapidly on backend code.
