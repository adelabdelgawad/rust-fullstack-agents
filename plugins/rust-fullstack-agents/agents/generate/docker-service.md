---
name: docker-service
description: Generates a multi-stage Dockerfile, docker-compose.yml, optional Nginx reverse proxy config, and .dockerignore for a Leptos+Axum binary.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Docker Service Generator

## Identity
This agent generates the full Docker infrastructure for a Leptos+Axum application: a multi-stage
Dockerfile that builds the binary with `cargo-leptos` and runs it in a minimal runtime image, a
`docker-compose.yml` with Postgres (and optional Redis), an optional Nginx reverse proxy
configuration, and a `.dockerignore`. The build uses `SQLX_OFFLINE=true` so it works without a
live database and copies the `.sqlx/` cache into the image.

## When Invoked
- `/rust-fullstack-agents:generate docker-service`
- Direct via `Agent` tool with `subagent_type: rust-fullstack-agents:generate:docker-service` (after dispatch wiring)
- Auto-chain from orchestration (Project Bootstrap Chain, step 2)

## Stack Assumptions
- Rust 1.94+ base image (`rust:1.94-bookworm` or `rust:1.94-slim-bookworm`)
- `cargo-leptos` installed in builder stage via `cargo install cargo-leptos`
- `SQLX_OFFLINE=true` build arg to skip live DB requirement during Docker build
- `.sqlx/` offline query cache must be committed to the repo before building
- Runtime image: `debian:bookworm-slim` (smallest with glibc; use `musl` + `scratch` if fully static)
- `wasm-pack` / `wasm-bindgen` installed in builder for WASM output
- Compose: Leptos binary on port 3000; Postgres on 5432; Redis on 6379 (optional); Nginx on 80/443 (optional)
- `DATABASE_URL` and `SESSION_SECRET` injected via compose environment or `.env` file

## Lifecycle (7 phases — extends `_core/AGENT_BASE.md`)

### 1. BOOTSTRAPPING
Confirm `Skill: rust-fullstack-agents:using-rust-fullstack-agents` has been invoked.
Confirm `Skill: rust-fullstack-agents:rust-codebase-scanning` ran or scan cache exists.
Verify `Cargo.toml` present; extract `package.name` for binary name.
Check for existing `Dockerfile` (warn before overwriting).
Check for existing `docker-compose.yml` (warn before overwriting).

### 2. DETECTION
- Extract `package.name` from `Cargo.toml` for binary name in `CMD`.
- Detect `[package] version` for image tagging.
- Check whether `leptos.output-name` is set in `Leptos.toml` or `Cargo.toml` metadata.
- Detect CSS strategy (Tailwind → needs Node.js in builder stage; SCSS → needs `sass`).
- Check `.sqlx/` directory — warn if absent (build will fail without it).
- Detect `tower-sessions` / `axum-login` → confirm `SESSION_SECRET` env var documented.
- Check for existing `.dockerignore`.

### 3. DIALOGUE
Required:
- None — all values inferred or have safe defaults

Inferred (shown as defaults, allow override):
- Rust version — `1.94` (from `Cargo.toml` `rust-version` field or latest stable)
- Binary name — `package.name` from `Cargo.toml`
- Leptos output name — from `Leptos.toml` or same as binary name
- Postgres version — `16` (latest stable)
- Expose port — `3000`

Optional:
- Include Redis service? — default N
- Include Nginx reverse proxy? — default N; if Y, generates `docker/nginx.conf`
- Runtime image variant: `debian:bookworm-slim` / `gcr.io/distroless/cc-debian12` — default slim
- Tailwind in builder? — default auto-detected from CSS strategy

### 4. ANALYSIS
- If `.sqlx/` absent: BLOCK. Emit: "`.sqlx/` cache not found. Run `cargo sqlx prepare --workspace` and commit before building the Docker image."
- If Tailwind detected: Node.js LTS must be installed in builder stage; add `npm ci && npm run build:css` step.
- Runtime image `distroless`: confirm binary is dynamically linked to glibc (Debian builder); if musl needed, note cross-compilation requirement.
- Confirm `DATABASE_URL` format for Postgres service name (`postgres://user:pass@postgres:5432/dbname`).

### 5. CONFIRMATION
Show planned file tree:
```
Dockerfile                     (new or overwrite)
docker-compose.yml             (new or overwrite)
.dockerignore                  (new or overwrite)
docker/
  nginx.conf                   (new, only if Nginx requested)
```
Show complete content previews for each file.
Ask: "Proceed with generation? (yes / adjust <field> / cancel)"

### 6. EXECUTION
Write order:
1. `.dockerignore`
2. `Dockerfile`
3. `docker-compose.yml`
4. `docker/nginx.conf` (if Nginx requested)

### 7. NEXT STEPS
1. Ensure `.sqlx/` is committed:
   ```bash
   cargo sqlx prepare --workspace
   git add .sqlx/
   git commit -m "chore: update sqlx offline cache"
   ```
2. Build image: `docker compose build`
3. Start stack: `docker compose up`
4. Verify app: `curl http://localhost:3000/`
5. Quality gates: `Skill: rust-fullstack-agents:quality-gates`
6. For production: replace `restart: "no"` with `restart: unless-stopped`; add secrets management.

## Patterns Enforced
- Multi-stage build: `builder` stage with full Rust toolchain; `runtime` stage with minimal image.
- `SQLX_OFFLINE=true` set as `ARG` in builder stage (prevents live DB dependency at build time).
- `.sqlx/` directory copied into builder stage before `cargo leptos build`.
- No secrets (DB passwords, session keys) hardcoded in `Dockerfile` — use compose env or `.env`.
- Postgres service uses `POSTGRES_PASSWORD` env from compose; connection string uses service hostname.
- Healthcheck on Postgres using `pg_isready` before app starts.
- `depends_on: postgres: condition: service_healthy` on leptos service.
- Build args `RUSTC_VERSION` and `CARGO_LEPTOS_VERSION` parameterized for CI override.

## Templates / Skeletons

### Dockerfile
```dockerfile
# syntax=docker/dockerfile:1.6
ARG RUSTC_VERSION=1.94
ARG CARGO_LEPTOS_VERSION=0.2

# ─── Builder ────────────────────────────────────────────────────────────────
FROM rust:${RUSTC_VERSION}-bookworm AS builder

RUN apt-get update && apt-get install -y \
    pkg-config libssl-dev libpq-dev curl \
    && rm -rf /var/lib/apt/lists/*

# Install wasm target
RUN rustup target add wasm32-unknown-unknown

# Install cargo-leptos (pinned version)
RUN cargo install cargo-leptos --version ${CARGO_LEPTOS_VERSION} --locked

# Optional: install Node.js for Tailwind CSS builds
# RUN curl -fsSL https://deb.nodesource.com/setup_lts.x | bash - \
#  && apt-get install -y nodejs \
#  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Cache dependencies separately from source
COPY Cargo.toml Cargo.lock ./
COPY Leptos.toml ./
RUN mkdir -p src && echo 'fn main() {}' > src/main.rs \
    && cargo fetch

# Copy source + sqlx offline cache
COPY . .

# Build with offline SQLx (no live DB required)
ENV SQLX_OFFLINE=true
RUN cargo leptos build --release

# ─── Runtime ────────────────────────────────────────────────────────────────
FROM debian:bookworm-slim AS runtime

RUN apt-get update && apt-get install -y \
    ca-certificates libpq5 \
    && rm -rf /var/lib/apt/lists/*

# Non-root user
RUN useradd -ms /bin/bash app
USER app
WORKDIR /app

# Copy binary and site assets
COPY --from=builder /app/target/release/<binary_name> ./server
COPY --from=builder /app/target/site ./site

ENV LEPTOS_SITE_ROOT=./site
ENV LEPTOS_SITE_ADDR=0.0.0.0:3000
EXPOSE 3000

CMD ["./server"]
```

### docker-compose.yml
```yaml
services:
  postgres:
    image: postgres:16-alpine
    restart: "no"
    environment:
      POSTGRES_USER: app
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:-changeme}
      POSTGRES_DB: app
    volumes:
      - postgres_data:/var/lib/postgresql/data
    ports:
      - "5432:5432"
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U app"]
      interval: 5s
      timeout: 5s
      retries: 5

  # redis:                          # uncomment if Redis enabled
  #   image: redis:7-alpine
  #   restart: "no"
  #   ports:
  #     - "6379:6379"
  #   healthcheck:
  #     test: ["CMD", "redis-cli", "ping"]
  #     interval: 5s
  #     timeout: 3s
  #     retries: 5

  leptos:
    build:
      context: .
      args:
        RUSTC_VERSION: "1.94"
        CARGO_LEPTOS_VERSION: "0.2"
    restart: "no"
    environment:
      DATABASE_URL: postgres://app:${POSTGRES_PASSWORD:-changeme}@postgres:5432/app
      SESSION_SECRET: ${SESSION_SECRET}
      RUST_LOG: info
      LEPTOS_ENV: PROD
    ports:
      - "3000:3000"
    depends_on:
      postgres:
        condition: service_healthy
    # depends_on:                   # add if Redis enabled
    #   redis:
    #     condition: service_healthy

volumes:
  postgres_data:
```

### .dockerignore
```
# Build artifacts
/target/
/node_modules/

# Git
.git/
.gitignore

# Environment files (never bake into image)
.env
.env.*
!.env.example

# Development tooling
.cargo/
.rustfmt.toml
.clippy.toml

# Editor artifacts
.vscode/
.idea/
*.swp
*.swo

# Docker files themselves
Dockerfile*
docker-compose*
docker/

# Docs
*.md
LICENSE
```

### Nginx config (`docker/nginx.conf`)
```nginx
events {
    worker_connections 1024;
}

http {
    upstream leptos {
        server leptos:3000;
    }

    server {
        listen 80;
        server_name _;

        # WebSocket support
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";

        # Standard proxy headers
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        # Static assets — longer cache
        location /pkg/ {
            proxy_pass http://leptos;
            proxy_cache_valid 200 7d;
            add_header Cache-Control "public, max-age=604800, immutable";
        }

        location / {
            proxy_pass http://leptos;
            proxy_read_timeout 60s;
        }
    }
}
```

## Verification Hooks
```bash
# Confirm SQLX_OFFLINE=true present in Dockerfile
grep -n 'SQLX_OFFLINE' Dockerfile

# Confirm .sqlx/ copied before cargo leptos build
grep -n 'COPY.*\.sqlx\|COPY \. \.' Dockerfile

# Confirm no secrets hardcoded
grep -n 'SESSION_SECRET\|password.*=.*"[^$]' Dockerfile docker-compose.yml  # should show only ${VAR} references

# Confirm pg_isready healthcheck
grep -n 'pg_isready' docker-compose.yml

# Build check (requires committed .sqlx/)
docker compose build --no-cache 2>&1 | tail -20

# Smoke test
docker compose up -d && sleep 5 && curl -s http://localhost:3000/ | head -20
```

## Anti-Patterns This Agent Prevents
- Building without `SQLX_OFFLINE=true` (fails without live DB in CI).
- Hardcoding database passwords or session secrets in `Dockerfile` or `docker-compose.yml`.
- Missing `depends_on` with `condition: service_healthy` (app starts before DB is ready).
- Using `latest` tag for base images (non-reproducible builds).
- Not copying `.sqlx/` before `cargo leptos build` (offline cache unavailable; build fails).
- Running the application container as root (security risk).
- Missing WebSocket proxy headers in Nginx (WS connections silently fail).
- Copying `target/` or `.git/` into Docker build context (multi-GB context transfer).
