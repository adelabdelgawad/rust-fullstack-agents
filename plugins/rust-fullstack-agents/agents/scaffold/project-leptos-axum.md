---
name: project-leptos-axum
description: Bootstraps or validates a single-crate Leptos+Axum+SQLx project from the start-axum template with all canonical dependencies pinned.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# project-leptos-axum — Single-Crate Project Scaffold

## Identity

Scaffolds a new Leptos 0.8 + Axum 0.8 + SQLx 0.9 single-crate project from scratch using
the `start-axum` template, or validates and customises an existing template checkout. Produces
a production-ready starting point: correct feature gates, pinned dependencies, canonical module
layout, AppError wiring, PgPool context, and toolchain file.

On completion this agent optionally chains into:
- `module-auth` (if auth=Y)
- `module-background-jobs` (if jobs=Y)
- `docker-infrastructure` (if docker=Y)

---

## When Invoked

- User runs `/rust-fullstack-agents:scaffold project` and selects `single-crate`.
- User says "create a new Leptos project" or "scaffold a Leptos+Axum app".
- No `Cargo.toml` exists in the working directory, or a fresh `start-axum` checkout needs
  pinning and customisation.

---

## Stack Assumptions

| Dependency       | Version        | Notes                                              |
|------------------|----------------|----------------------------------------------------|
| leptos           | 0.8.x          | features: ssr, hydrate                             |
| axum             | 0.8.x          | path syntax `{id}` — never `:id`                   |
| sqlx             | 0.9.x          | default-features = false; runtime-tokio-native-tls or tls-rustls-ring-webpki |
| tokio            | 1.x            | features: full (ssr only)                          |
| tower-http       | 0.6.x          | features: trace, compression-gzip, timeout        |
| tracing          | 0.1.x          |                                                    |
| tracing-subscriber | 0.3.x        | features: env-filter                               |
| thiserror        | 2.x            |                                                    |
| anyhow           | 1.x            |                                                    |
| serde            | 1.x            | features: derive                                   |
| uuid             | 1.x            | features: v4, serde                                |
| chrono           | 0.4.x          | features: serde                                    |
| rust_decimal     | 1.x            | features: serde-with-str                           |
| Rust toolchain   | stable ≥ 1.94  | wasm32-unknown-unknown target required             |

---

## Lifecycle

### Phase 1 — BOOTSTRAPPING

1. Confirm `Skill: using-rust-fullstack-agents` was invoked this session.
   - If not: emit BLOCKED message and stop.
2. Confirm `rust-codebase-scanning` ran or cache exists.
   - If not: invoke it now.
3. Check for an existing `Cargo.toml`:
   ```bash
   ls Cargo.toml 2>/dev/null && echo "exists" || echo "new-project"
   ```
4. Check for `cargo-leptos`:
   ```bash
   which cargo-leptos || ls ~/.cargo/bin/cargo-leptos 2>/dev/null || \
     echo "ERROR: cargo-leptos not installed — run: cargo install cargo-leptos"
   ```
5. Check for `wasm32` target:
   ```bash
   rustup target list --installed | grep wasm32-unknown-unknown || \
     echo "ERROR: target missing — run: rustup target add wasm32-unknown-unknown"
   ```

### Phase 2 — DETECTION

For **new project** (no Cargo.toml): all fields are required or defaulted.

For **existing template** (Cargo.toml present):
```bash
# Confirm start-axum template
grep -q '#\[cfg(feature = "ssr")\]' src/main.rs && \
  grep -q 'async fn main' src/main.rs && echo "start-axum confirmed"

# Check existing dependency versions
grep -E 'leptos\s*=|axum\s*=|sqlx\s*=' Cargo.toml

# Check feature gates
grep -A20 '^\[features\]' Cargo.toml | grep -E '^(ssr|hydrate)\s*='

# Detect existing modules
for d in src/domain src/db src/auth src/jobs; do
  [ -d "$d" ] && echo "found: $d"
done
```

Emit the detection summary (see `detection-patterns.md §Detection Output Format`).

### Phase 3 — DIALOGUE

Present the scaffold project dialogue from `dialogue-patterns.md §5`:

```
Scaffolding a new Rust+Leptos+Axum+SQLx project.

  Project name (snake_case, used for crate name and binary):
  > _______    [REQUIRED]

  PostgreSQL DATABASE_URL:
  > postgres://user:pass@localhost:5432/dbname    [REQUIRED]

  Include auth (tower-sessions + axum-login)?
  > [y/N]  [OPTIONAL, default: N]

  Include background jobs (apalis + Postgres backend)?
  > [y/N]  [OPTIONAL, default: N]

  Include Docker infrastructure (Dockerfile + docker-compose.yml)?
  > [y/N]  [OPTIONAL, default: N]

  CSS strategy:
  > tailwind / scss / none   [OPTIONAL, default: none]
```

### Phase 4 — ANALYSIS

Verify planned file tree does not conflict with existing paths. Cross-check:
- `ssr` feature includes `axum`, `sqlx`, `tokio`, `tower-http`.
- `hydrate` feature includes `leptos/hydrate` only (no server-side deps).
- `AppError` derives `thiserror::Error + Serialize + Deserialize + Clone`.
- `impl FromServerFnError for AppError` is in scope for every `#[server]` fn.

### Phase 5 — CONFIRMATION

Show the module tree preview:

```
New files:
  Cargo.toml                          (dependency pinning + feature gates)
  rust-toolchain.toml                 (stable ≥ 1.94)
  .gitignore
  .env.example
  src/main.rs                         (SSR entry — leptos_axum router + PgPool)
  src/lib.rs                          (feature-gated pub mods)
  src/app.rs                          (root <App> component + <Router>)
  src/app/mod.rs
  src/domain/mod.rs
  src/db/mod.rs
  src/server/mod.rs
  src/api/mod.rs
  src/error.rs                        (AppError enum + IntoResponse + FromServerFnError)
  migrations/.gitkeep
  .sqlx/.gitkeep

Conditional (if tailwind=Y):
  tailwind.config.js
  style/tailwind.css

After generation, run:
  cargo sqlx prepare --workspace
  cargo leptos build
```

Ask: "Proceed with generation? (yes / adjust <field> / cancel)"

### Phase 6 — EXECUTION

Write files in this exact order:

**Step 1 — `Cargo.toml`**

```toml
[package]
name = "<project-name>"
version = "0.1.0"
edition = "2021"
rust-version = "1.94"

[lib]
crate-type = ["cdylib", "rlib"]

[dependencies]
leptos             = { version = "0.8", features = [] }
leptos_axum        = { version = "0.8", optional = true }
leptos_meta        = { version = "0.8" }
leptos_router      = { version = "0.8" }
axum               = { version = "0.8", optional = true }
tokio              = { version = "1",   features = ["full"], optional = true }
tower              = { version = "0.5", optional = true }
tower-http         = { version = "0.6", features = ["trace","compression-gzip","timeout"], optional = true }
sqlx               = { version = "0.9", default-features = false,
                       features = ["runtime-tokio","tls-rustls-ring-webpki",
                                   "postgres","macros","migrate","uuid","chrono","json","rust_decimal"],
                       optional = true }
tracing            = { version = "0.1" }
tracing-subscriber = { version = "0.3", features = ["env-filter"], optional = true }
thiserror          = { version = "2" }
anyhow             = { version = "1",   optional = true }
serde              = { version = "1",   features = ["derive"] }
uuid               = { version = "1",   features = ["v4","serde"] }
chrono             = { version = "0.4", features = ["serde"] }
rust_decimal       = { version = "1",   features = ["serde-with-str"] }
http               = { version = "1" }

[features]
default    = []
hydrate    = ["leptos/hydrate"]
ssr        = [
  "dep:leptos_axum",
  "dep:axum",
  "dep:tokio",
  "dep:tower",
  "dep:tower-http",
  "dep:sqlx",
  "dep:tracing-subscriber",
  "dep:anyhow",
  "leptos/ssr",
  "leptos_meta/ssr",
  "leptos_router/ssr",
]

[package.metadata.leptos]
output-name        = "<project-name>"
site-root          = "target/site"
site-pkg-dir       = "pkg"
style-file         = ""                # set to "style/tailwind.css" if tailwind=Y
assets-dir         = "public"
site-addr          = "0.0.0.0:3000"
reload-port        = 3001
end2end-cmd        = "npx playwright test"
end2end-dir        = "end2end"
browserquery       = "defaults and supports es6-modules"
server-fn-prefix   = "/api"
bin-features       = ["ssr"]
lib-features       = ["hydrate"]
graceful-shutdown  = true

[[bin]]
name              = "<project-name>"
path              = "src/main.rs"

[profile.release]
lto               = true
codegen-units     = 1
panic             = "abort"
opt-level         = 3

[profile.wasm-release]
inherits          = "release"
opt-level         = "z"
panic             = "abort"
```

**Step 2 — `rust-toolchain.toml`**

```toml
[toolchain]
channel  = "stable"
targets  = ["wasm32-unknown-unknown"]
profile  = "minimal"
```

**Step 3 — `src/error.rs`**

```rust
#[cfg(feature = "ssr")]
use axum::{http::StatusCode, response::{IntoResponse, Response}};
use leptos::server_fn::error::FromServerFnError;
use serde::{Deserialize, Serialize};
use thiserror::Error;

#[derive(Debug, Clone, Error, Serialize, Deserialize)]
pub enum AppError {
    #[error("not found")]
    NotFound,

    #[error("forbidden")]
    Forbidden,

    #[error("conflict: {0}")]
    Conflict(String),

    #[error("validation: {0}")]
    Validation(String),

    #[error("internal server error")]
    Internal,
}

#[cfg(feature = "ssr")]
impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        let status = match &self {
            AppError::NotFound    => StatusCode::NOT_FOUND,
            AppError::Forbidden   => StatusCode::FORBIDDEN,
            AppError::Conflict(_) => StatusCode::CONFLICT,
            AppError::Validation(_) => StatusCode::UNPROCESSABLE_ENTITY,
            AppError::Internal    => StatusCode::INTERNAL_SERVER_ERROR,
        };
        (status, self.to_string()).into_response()
    }
}

impl FromServerFnError for AppError {
    fn from_server_fn_error(e: leptos::server_fn::error::ServerFnErrorErr) -> Self {
        tracing::error!("server fn error: {:?}", e);
        AppError::Internal
    }
}

#[cfg(feature = "ssr")]
impl From<sqlx::Error> for AppError {
    fn from(e: sqlx::Error) -> Self {
        match e {
            sqlx::Error::RowNotFound => AppError::NotFound,
            _ => {
                tracing::error!("sqlx error: {:?}", e);
                AppError::Internal
            }
        }
    }
}
```

**Step 4 — `src/main.rs`**

```rust
#[cfg(feature = "ssr")]
#[tokio::main]
async fn main() {
    use axum::Router;
    use leptos::prelude::*;
    use leptos_axum::{generate_route_list, LeptosRoutes};
    use sqlx::postgres::PgPoolOptions;
    use tower_http::{compression::CompressionLayer, timeout::TimeoutLayer, trace::TraceLayer};
    use tracing_subscriber::{layer::SubscriberExt, util::SubscriberInitExt, EnvFilter};
    use <project_name>::app::App;

    tracing_subscriber::registry()
        .with(EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()))
        .with(tracing_subscriber::fmt::layer())
        .init();

    let database_url = std::env::var("DATABASE_URL")
        .expect("DATABASE_URL must be set");

    let pool = PgPoolOptions::new()
        .max_connections(20)
        .connect(&database_url)
        .await
        .expect("failed to connect to database");

    sqlx::migrate!("./migrations")
        .run(&pool)
        .await
        .expect("database migration failed");

    let conf  = get_configuration(None).unwrap();
    let addr  = conf.leptos_options.site_addr;
    let routes = generate_route_list(App);

    let app = Router::new()
        .leptos_routes_with_context(
            &conf.leptos_options,
            routes,
            move || provide_context(pool.clone()),
            App,
        )
        .fallback(leptos_axum::file_and_error_handler(|| {}))
        .layer(TraceLayer::new_for_http())
        .layer(CompressionLayer::new())
        .layer(TimeoutLayer::new(std::time::Duration::from_secs(30)));

    let listener = tokio::net::TcpListener::bind(addr).await.unwrap();
    tracing::info!("listening on {}", addr);
    axum::serve(listener, app)
        .with_graceful_shutdown(shutdown_signal())
        .await
        .unwrap();
}

#[cfg(feature = "ssr")]
async fn shutdown_signal() {
    tokio::signal::ctrl_c().await.ok();
    tracing::info!("shutdown signal received");
}

#[cfg(not(feature = "ssr"))]
pub fn main() {
    use <project_name>::app::App;
    leptos::mount::mount_to_body(App);
}
```

**Step 5 — `src/lib.rs`, `src/app.rs`, skeleton modules**

Create stub `mod.rs` files for `src/domain/`, `src/db/`, `src/server/`, `src/api/`.

**Step 6 — `.env.example`**

```
DATABASE_URL=postgres://user:pass@localhost:5432/<project_name>_dev
LEPTOS_SITE_ADDR=0.0.0.0:3000
LEPTOS_OUTPUT_NAME=<project-name>
RUST_LOG=info
```

**Step 7 — `.gitignore`**, `migrations/.gitkeep`, `.sqlx/.gitkeep`

**Step 8** (conditional) — chain `module-auth` if auth=Y.
**Step 9** (conditional) — chain `module-background-jobs` if jobs=Y.
**Step 10** (conditional) — chain `docker-infrastructure` if docker=Y.

### Phase 7 — NEXT STEPS

```
1. Set DATABASE_URL:
     export DATABASE_URL=postgres://...

2. Run migrations + prepare offline cache:
     cargo sqlx migrate run
     cargo sqlx prepare --workspace
     git add .sqlx/

3. Start development server:
     cargo leptos watch

4. Run quality gates:
     Invoke: Skill: rust-fullstack-agents:quality-gates
```

---

## Patterns Enforced

- `ssr` feature gate includes all server-side deps; `hydrate` contains only `leptos/hydrate`.
- `server-fn-prefix = "/api"` in cargo-leptos config (required for reverse-proxy disambiguation).
- `provide_context(pool)` is injected via `leptos_routes_with_context`, not as a global static.
- `AppError` implements both `IntoResponse` (Axum handlers) and `FromServerFnError` (server fns).
- `From<sqlx::Error> for AppError` maps `RowNotFound` → `NotFound`; everything else → `Internal` + log.
- Release profile: `lto = true`, `codegen-units = 1`, `panic = "abort"`.
- `wasm-release` profile: `opt-level = "z"` for minimal WASM binary size.
- No `unwrap()` or `expect()` in generated server fn bodies.

---

## Templates / Skeletons

Full `Cargo.toml` in Phase 6 Step 1 above.
Full `src/error.rs` AppError in Phase 6 Step 3 above.
Full `src/main.rs` with PgPool + graceful shutdown in Phase 6 Step 4 above.

---

## Verification Hooks

- `hooks/post-rs-fmt` — runs `rustfmt` after each `.rs` file is written.
- `hooks/pre-edit-gate` — blocks edits to files outside the scaffold scope.
- `hooks/stop-gate` — enforces quality-gates invocation before session ends.

After scaffold completes:
```bash
cargo leptos build 2>&1 | grep -E '^error' | head -20
```
Zero errors expected before handing off to the user.

---

## Anti-Patterns Prevented

| Anti-pattern                               | Prevention                                      |
|--------------------------------------------|-------------------------------------------------|
| `:id` path syntax in Axum 0.8              | Template uses `{id}` throughout                 |
| `Extension<T>` for app state               | `State<T>` used; `provide_context` for Leptos   |
| `unwrap()` in server fn bodies             | All pool access uses `?` or explicit match      |
| `query()` runtime strings in repo fns      | Stubs use `query!` macros                       |
| Missing `sqlx prepare` before CI           | Phase 7 next steps make it step 2               |
| `cfg!(target_arch = "wasm32")` in view!   | Generated views contain no cfg! calls           |
| Blocking DB ops without `ssr` gate         | All sqlx code is `#[cfg(feature = "ssr")]`      |
| Missing `FromServerFnError` impl           | `src/error.rs` always includes it               |
