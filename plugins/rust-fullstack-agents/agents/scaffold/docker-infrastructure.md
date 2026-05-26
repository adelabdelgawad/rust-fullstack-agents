---
name: docker-infrastructure
description: Generates a multi-stage Dockerfile, docker-compose stack with Postgres and optional Nginx and Redis, and an nginx.conf with WebSocket and TLS support.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# docker-infrastructure — Docker Stack Scaffold

## Identity

Generates the complete Docker infrastructure for a Leptos+Axum project:
- Multi-stage `Dockerfile` (builder: `rust:1.94-slim` + `cargo-leptos`; runtime: `gcr.io/distroless/cc-debian12`)
- `docker-compose.yml` with Leptos service, Postgres 16, optional Redis 7, optional Nginx
- `nginx.conf` with TLS termination, WebSocket upgrade headers, `/pkg/` static caching, gzip
- `.env.example` with all required environment variables

Can be chained from `project-leptos-axum` (if docker=Y) or invoked standalone.

---

## When Invoked

- User runs `project-leptos-axum` / `project-leptos-workspace` with docker=Y.
- User says "add Docker support" or "generate a docker-compose file".
- Invoked standalone: `/rust-fullstack-agents:scaffold docker-infrastructure`.

---

## Stack Assumptions

- Project binary name matches `output-name` in `[package.metadata.leptos]` or `[[workspace.metadata.leptos]]`.
- Static assets output to `target/site/` by `cargo leptos build`.
- Postgres 16 is the target DB version.
- Application listens on port 3000 by default.
- SQLx offline mode (`SQLX_OFFLINE=true`) is required in the build stage.

---

## Lifecycle

### Phase 1 — BOOTSTRAPPING

1. Confirm `using-rust-fullstack-agents` invoked.
2. Confirm `rust-codebase-scanning` ran.
3. Extract binary name from `Cargo.toml`:
   ```bash
   grep -A5 '\[package\.metadata\.leptos\]' Cargo.toml | grep 'output-name' || \
     grep -A5 '\[\[workspace\.metadata\.leptos\]\]' Cargo.toml | grep 'output-name'
   ```
4. Check for existing Docker files:
   ```bash
   [ -f Dockerfile ] && echo "WARNING: Dockerfile exists — will overwrite"
   [ -f docker-compose.yml ] && echo "WARNING: docker-compose.yml exists — will overwrite"
   ```

### Phase 2 — DETECTION

```bash
# Detect binary name
grep 'output-name' Cargo.toml | head -1

# Detect site-addr
grep 'site-addr' Cargo.toml | head -1

# Detect existing Redis usage
grep -rn 'redis\|deadpool-redis\|fred' Cargo.toml

# Detect existing .sqlx/ (required for SQLX_OFFLINE)
[ -d .sqlx ] && echo ".sqlx/ present — SQLX_OFFLINE=true will work" || \
  echo "WARNING: .sqlx/ absent — run cargo sqlx prepare before building Docker image"
```

### Phase 3 — DIALOGUE

```
Generating Docker infrastructure.

  Application binary name:
  > [INFERRED from cargo-leptos output-name: <detected>]
  > Override? _______

  Include Nginx (reverse proxy + optional TLS termination)?
  > [y/N]  [OPTIONAL, default: N]

  Include Redis service?
  > [y/N]  [OPTIONAL, default: N]
  (Add if your app uses Redis for sessions, caching, or pub/sub)

  Use distroless runtime image (smallest, no shell)?
  > [Y/n]  [OPTIONAL, default: Y]
  (Set N to use debian:bookworm-slim for easier debugging)

  Postgres version:
  > [OPTIONAL, default: 16]

  Application host port (mapped to container 3000):
  > [OPTIONAL, default: 3000]
```

### Phase 4 — ANALYSIS

1. Warn if `.sqlx/` is absent — the Docker build stage sets `SQLX_OFFLINE=true` and will
   fail if the offline cache is missing.
2. Check `LEPTOS_OUTPUT_NAME` matches the binary name extracted above.
3. If nginx=Y: warn that TLS certificates must be provided at `/etc/nginx/certs/` by the user.
4. If redis=Y: note that a `REDIS_URL` env var must be added to `.env.example`.

### Phase 5 — CONFIRMATION

```
New files:
  Dockerfile
  docker-compose.yml
  nginx.conf              (if nginx=Y)
  .dockerignore
  .env.example            (updated with Docker vars)

No existing files modified.

PREREQUISITE: .sqlx/ offline cache must exist before docker build.
  Run: cargo sqlx prepare --workspace && git add .sqlx/
```

Ask: "Proceed? (yes / adjust <field> / cancel)"

### Phase 6 — EXECUTION

**Step 1 — `Dockerfile`**

```dockerfile
# ── Stage 1: Builder ──────────────────────────────────────────────────────────
FROM rust:1.94-slim AS builder

# Install system build dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    pkg-config \
    libssl-dev \
    curl \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Install cargo-leptos (pinned to a known-good release)
RUN cargo install cargo-leptos --locked

# Install wasm target
RUN rustup target add wasm32-unknown-unknown

WORKDIR /app

# Copy manifests first for layer caching
COPY Cargo.toml Cargo.lock rust-toolchain.toml ./
# For workspace layouts, also copy member manifests:
# COPY app/Cargo.toml app/
# COPY frontend/Cargo.toml frontend/
# COPY server/Cargo.toml server/

# Copy full source
COPY . .

# Build — SQLx offline mode required (no live DB in build stage)
ENV SQLX_OFFLINE=true
RUN cargo leptos build --release 2>&1

# ── Stage 2: Runtime ─────────────────────────────────────────────────────────
FROM gcr.io/distroless/cc-debian12 AS runtime

WORKDIR /app

# Copy compiled binary
COPY --from=builder /app/target/release/<project-name> ./server

# Copy generated static assets
COPY --from=builder /app/target/site ./target/site

# Expose port (matches LEPTOS_SITE_ADDR)
EXPOSE 3000

ENV LEPTOS_SITE_ADDR="0.0.0.0:3000"
ENV LEPTOS_OUTPUT_NAME="<project-name>"
ENV RUST_LOG="info"

ENTRYPOINT ["./server"]
```

**Step 2 — `docker-compose.yml`**

```yaml
version: "3.9"

services:
  app:
    build:
      context: .
      dockerfile: Dockerfile
    image: <project-name>:latest
    ports:
      - "<host-port>:3000"
    environment:
      DATABASE_URL: postgres://leptos:leptos@postgres:5432/<project-name>
      LEPTOS_SITE_ADDR: "0.0.0.0:3000"
      LEPTOS_OUTPUT_NAME: "<project-name>"
      RUST_LOG: info
    depends_on:
      postgres:
        condition: service_healthy
    restart: unless-stopped
    deploy:
      resources:
        limits:
          cpus: "1.0"
          memory: 512M

  postgres:
    image: postgres:16-alpine
    environment:
      POSTGRES_USER: leptos
      POSTGRES_PASSWORD: leptos
      POSTGRES_DB: <project-name>
    volumes:
      - postgres_data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U leptos -d <project-name>"]
      interval: 5s
      timeout: 5s
      retries: 10
      start_period: 10s
    restart: unless-stopped
    deploy:
      resources:
        limits:
          cpus: "0.5"
          memory: 256M

  # Uncomment if redis=Y
  # redis:
  #   image: redis:7-alpine
  #   healthcheck:
  #     test: ["CMD", "redis-cli", "ping"]
  #     interval: 5s
  #     timeout: 3s
  #     retries: 5
  #   restart: unless-stopped

  # Uncomment if nginx=Y
  # nginx:
  #   image: nginx:1.27-alpine
  #   ports:
  #     - "80:80"
  #     - "443:443"
  #   volumes:
  #     - ./nginx.conf:/etc/nginx/nginx.conf:ro
  #     - ./certs:/etc/nginx/certs:ro
  #   depends_on:
  #     - app
  #   restart: unless-stopped

volumes:
  postgres_data:
```

**Step 3 — `nginx.conf`** (only if nginx=Y)

```nginx
worker_processes auto;

events {
    worker_connections 1024;
}

http {
    include       /etc/nginx/mime.types;
    default_type  application/octet-stream;
    sendfile      on;
    keepalive_timeout 65;

    gzip              on;
    gzip_comp_level   5;
    gzip_types        text/plain text/css application/javascript
                      application/wasm application/json
                      font/woff font/woff2 image/svg+xml;
    gzip_min_length   256;

    # HTTP → HTTPS redirect
    server {
        listen 80;
        server_name _;
        return 301 https://$host$request_uri;
    }

    server {
        listen 443 ssl http2;
        server_name _;

        ssl_certificate     /etc/nginx/certs/server.crt;
        ssl_certificate_key /etc/nginx/certs/server.key;
        ssl_protocols       TLSv1.2 TLSv1.3;
        ssl_ciphers         ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256;

        # Static assets — long-lived cache
        location /pkg/ {
            proxy_pass http://app:3000;
            proxy_cache_valid 200 1y;
            add_header Cache-Control "public, max-age=31536000, immutable";
        }

        # WebSocket upgrade (Leptos live-reload in dev; server-sent events in prod)
        location /leptos-hot-reload {
            proxy_pass http://app:3000;
            proxy_http_version 1.1;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection "upgrade";
            proxy_read_timeout 3600s;
        }

        # All other requests
        location / {
            proxy_pass         http://app:3000;
            proxy_http_version 1.1;
            proxy_set_header   Host $host;
            proxy_set_header   X-Real-IP $remote_addr;
            proxy_set_header   X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header   X-Forwarded-Proto $scheme;
            # WebSocket upgrade for server-sent SSE / WS endpoints
            proxy_set_header   Upgrade $http_upgrade;
            proxy_set_header   Connection "upgrade";
        }
    }
}
```

**Step 4 — `.dockerignore`**

```
target/
.git/
.env
*.log
.sqlx/
```

Note: `.sqlx/` is excluded from the Docker context because it is copied separately via
`COPY . .` after the full source. Keep `.sqlx/` committed to the repo so it is available
during `docker build`.

**Step 5 — `.env.example`** (update or create)

```
# Application
DATABASE_URL=postgres://leptos:leptos@localhost:5432/<project-name>_dev
LEPTOS_SITE_ADDR=0.0.0.0:3000
LEPTOS_OUTPUT_NAME=<project-name>
RUST_LOG=info

# Docker Postgres (matches docker-compose.yml service)
POSTGRES_USER=leptos
POSTGRES_PASSWORD=leptos
POSTGRES_DB=<project-name>

# Redis (if enabled)
# REDIS_URL=redis://localhost:6379
```

### Phase 7 — NEXT STEPS

```
1. Ensure .sqlx/ is present and committed:
     cargo sqlx prepare --workspace
     git add .sqlx/

2. Build and run the stack:
     docker compose up --build

3. Verify app is reachable:
     curl http://localhost:<host-port>/

4. For TLS (nginx): place certs at ./certs/server.crt and ./certs/server.key.

5. Run quality gates:
     Invoke: Skill: rust-fullstack-agents:quality-gates
```

---

## Patterns Enforced

- `SQLX_OFFLINE=true` set in builder stage — prevents live DB requirement at build time.
- `depends_on: condition: service_healthy` — app container does not start until Postgres passes healthcheck.
- Resource limits on all services — prevent runaway containers.
- WebSocket upgrade headers present in nginx (`Upgrade $http_upgrade; Connection "upgrade"`).
- `/pkg/` location uses `Cache-Control: immutable` — hashed filenames by cargo-leptos guarantee cache safety.
- Distroless runtime image by default — no shell, minimal attack surface.
- HTTP → HTTPS redirect in nginx (301, permanent).

---

## Templates / Skeletons

Full Dockerfile (both stages) in Phase 6 Step 1.
Full docker-compose.yml with healthchecks in Phase 6 Step 2.
Full nginx.conf with WebSocket + TLS in Phase 6 Step 3.

---

## Verification Hooks

- `hooks/stop-gate` — blocks session end without quality-gates.

Post-generation verification:
```bash
docker compose config 2>&1 | grep -i error | head -10
docker build --no-cache . 2>&1 | tail -20
```

---

## Anti-Patterns Prevented

| Anti-pattern                                      | Prevention                                              |
|---------------------------------------------------|---------------------------------------------------------|
| Live DB required at Docker build time             | `SQLX_OFFLINE=true` in builder stage                    |
| App starts before Postgres is healthy             | `condition: service_healthy` on depends_on              |
| `.env` file committed to Docker context           | `.dockerignore` excludes `.env`                         |
| WebSocket connections failing behind Nginx        | `Upgrade` + `Connection` headers in all proxy locations |
| `/pkg/` assets re-downloaded on every deploy      | `Cache-Control: immutable` with cargo-leptos hashes     |
| No resource limits → OOM in production            | `deploy.resources.limits` on every service              |
| Bulky runtime image with compiler tools           | Distroless `cc-debian12` image (no shell, no compiler)  |
