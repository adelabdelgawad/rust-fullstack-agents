---
name: project-leptos-workspace
description: Bootstraps a multi-crate Cargo workspace for Leptos+Axum+SQLx with separate app, frontend, server, and migrations crates.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# project-leptos-workspace — Multi-Crate Workspace Scaffold

## Identity

Scaffolds a Cargo workspace where Leptos concerns are split across three crates:
`app/` (components, server fns, DTOs), `frontend/` (cdylib hydrate entry), and `server/`
(Axum binary, SQLx, migrations). This layout is used only when the user explicitly opts in
and provides a justification (non-Leptos server code, multiple binaries, or strict layer
enforcement requirements).

For most projects, use `project-leptos-axum` (single-crate) instead.

---

## When Invoked

- User runs `/rust-fullstack-agents:scaffold project` and selects `workspace`.
- User explicitly states: "I need separate crates for frontend and server."
- Justification categories accepted: non-Leptos server code sharing, multiple binary targets,
  enforced compile-time layer boundaries, or team-based crate ownership.

---

## Stack Assumptions

Same version pinning as `project-leptos-axum` with these additions:

| Crate        | Type       | Purpose                                         |
|--------------|------------|-------------------------------------------------|
| `app`        | `rlib`     | `#[component]`, `#[server]`, DTOs               |
| `frontend`   | `cdylib`   | WASM hydrate entry point only                   |
| `server`     | `bin`      | Axum router, SQLx, PgPool, migrations           |
| `migrations` | directory  | `.sql` files at workspace root (shared)         |

`[[workspace.metadata.leptos]]` uses `bin-package = "server"` and
`lib-package = "frontend"` (array-of-tables syntax — `[[double-brackets]]` required).

---

## Lifecycle

### Phase 1 — BOOTSTRAPPING

Same checks as `project-leptos-axum` Phase 1, with one addition:
```bash
# Confirm no existing workspace Cargo.toml to avoid overwrite
[ -f Cargo.toml ] && grep -q '^\[workspace\]' Cargo.toml && \
  echo "ERROR: workspace Cargo.toml already exists — use detection mode"
```

### Phase 2 — DETECTION

For a new workspace (no `Cargo.toml`): all required; no defaults available.

For an existing workspace:
```bash
# Detect members
grep -A20 '^\[workspace\]' Cargo.toml | grep -oE '"[^"]*"' | tr -d '"'

# Detect workspace.metadata.leptos
grep -q '^\[\[workspace\.metadata\.leptos\]\]' Cargo.toml && \
  echo "cargo-leptos workspace config found"

# Detect workspace.dependencies
grep -q '^\[workspace\.dependencies\]' Cargo.toml && \
  echo "shared dependency block found"
```

### Phase 3 — DIALOGUE

```
Scaffolding a multi-crate Leptos workspace.

  Project name (snake_case, used for crate names):
  > _______    [REQUIRED]

  Justification for workspace layout (required):
  > (non-Leptos server code / multiple binaries / layer enforcement / team ownership)
  > _______    [REQUIRED]

  PostgreSQL DATABASE_URL:
  > postgres://user:pass@localhost:5432/dbname    [REQUIRED]

  Include auth (tower-sessions + axum-login)?
  > [y/N]  [OPTIONAL, default: N]

  Include background jobs (apalis)?
  > [y/N]  [OPTIONAL, default: N]

  CSS strategy:
  > tailwind / scss / none   [OPTIONAL, default: none]
```

### Phase 4 — ANALYSIS

Cross-check planned layout:
- `app` crate must NOT have a `src/main.rs`; it is a library.
- `frontend` crate must NOT import `sqlx` or `axum` — only `app` and `leptos/hydrate`.
- `server` crate is the only binary; `[[bin]]` entry must reference `server/src/main.rs`.
- Workspace `resolver = "2"` is mandatory for feature unification across crates.
- Confirm `[workspace.metadata.leptos]` uses `[[double-brackets]]` (array-of-tables).

### Phase 5 — CONFIRMATION

```
New files:
  Cargo.toml                          (workspace root)
  rust-toolchain.toml
  .gitignore
  .env.example
  migrations/.gitkeep
  .sqlx/.gitkeep

  app/Cargo.toml
  app/src/lib.rs
  app/src/app.rs
  app/src/error.rs
  app/src/domain/mod.rs

  frontend/Cargo.toml
  frontend/src/lib.rs                 (WASM entry: leptos::mount_to_body)

  server/Cargo.toml
  server/src/main.rs                  (Axum + PgPool + leptos_axum router)
  server/src/db/mod.rs
  server/src/server/mod.rs

After generation, run:
  cargo sqlx prepare --workspace
  cargo leptos build
```

Ask: "Proceed? (yes / adjust <field> / cancel)"

### Phase 6 — EXECUTION

**Step 1 — Root `Cargo.toml`**

```toml
[workspace]
members   = ["app", "frontend", "server"]
resolver  = "2"

[workspace.dependencies]
leptos             = { version = "0.8", features = [] }
leptos_meta        = { version = "0.8" }
leptos_router      = { version = "0.8" }
leptos_axum        = { version = "0.8" }
axum               = { version = "0.8" }
tokio              = { version = "1", features = ["full"] }
tower-http         = { version = "0.6",
                       features = ["trace","compression-gzip","timeout"] }
sqlx               = { version = "0.9", default-features = false,
                       features = ["runtime-tokio","tls-rustls-ring-webpki",
                                   "postgres","macros","migrate",
                                   "uuid","chrono","json","rust_decimal"] }
tracing            = { version = "0.1" }
tracing-subscriber = { version = "0.3", features = ["env-filter"] }
thiserror          = { version = "2" }
serde              = { version = "1", features = ["derive"] }
uuid               = { version = "1", features = ["v4","serde"] }
chrono             = { version = "0.4", features = ["serde"] }
rust_decimal       = { version = "1", features = ["serde-with-str"] }

[[workspace.metadata.leptos]]
name              = "<project-name>"
bin-package       = "server"
lib-package       = "frontend"
output-name       = "<project-name>"
site-root         = "target/site"
site-pkg-dir      = "pkg"
style-file        = ""
assets-dir        = "public"
site-addr         = "0.0.0.0:3000"
reload-port       = 3001
server-fn-prefix  = "/api"
bin-features      = ["ssr"]
lib-features      = ["hydrate"]
graceful-shutdown = true

[profile.release]
lto             = true
codegen-units   = 1
panic           = "abort"

[profile.wasm-release]
inherits    = "release"
opt-level   = "z"
panic       = "abort"
```

**Step 2 — `app/Cargo.toml`**

```toml
[package]
name    = "<project-name>-app"
version = "0.1.0"
edition = "2021"

[lib]
crate-type = ["rlib"]

[dependencies]
leptos       = { workspace = true }
leptos_meta  = { workspace = true }
leptos_router = { workspace = true }
leptos_axum  = { workspace = true, optional = true }
axum         = { workspace = true, optional = true }
sqlx         = { workspace = true, optional = true }
tracing      = { workspace = true }
thiserror    = { workspace = true }
serde        = { workspace = true }
uuid         = { workspace = true }
chrono       = { workspace = true }
rust_decimal = { workspace = true }

[features]
hydrate = ["leptos/hydrate"]
ssr     = [
  "dep:leptos_axum",
  "dep:axum",
  "dep:sqlx",
  "leptos/ssr",
  "leptos_meta/ssr",
  "leptos_router/ssr",
]
```

**Step 3 — `frontend/Cargo.toml`**

```toml
[package]
name    = "<project-name>-frontend"
version = "0.1.0"
edition = "2021"

[lib]
crate-type = ["cdylib"]

[dependencies]
leptos = { workspace = true, features = ["hydrate"] }
<project-name>-app = { path = "../app", features = ["hydrate"] }
```

`frontend/src/lib.rs`:
```rust
use <project_name_app>::app::App;

#[wasm_bindgen::prelude::wasm_bindgen]
pub fn hydrate() {
    leptos::mount::hydrate_body(App);
}
```

**Step 4 — `server/Cargo.toml`**

```toml
[package]
name    = "<project-name>-server"
version = "0.1.0"
edition = "2021"

[[bin]]
name = "<project-name>"
path = "src/main.rs"

[dependencies]
<project-name>-app = { path = "../app", features = ["ssr"] }
leptos             = { workspace = true, features = ["ssr"] }
leptos_axum        = { workspace = true }
axum               = { workspace = true }
tokio              = { workspace = true }
tower-http         = { workspace = true }
sqlx               = { workspace = true }
tracing            = { workspace = true }
tracing-subscriber = { workspace = true }
```

**Step 5 — `server/src/main.rs`**

```rust
#[tokio::main]
async fn main() {
    use axum::Router;
    use leptos::prelude::*;
    use leptos_axum::{generate_route_list, LeptosRoutes};
    use sqlx::postgres::PgPoolOptions;
    use tower_http::{compression::CompressionLayer, timeout::TimeoutLayer, trace::TraceLayer};
    use tracing_subscriber::{layer::SubscriberExt, util::SubscriberInitExt, EnvFilter};
    use <project_name_app>::app::App;

    tracing_subscriber::registry()
        .with(EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()))
        .with(tracing_subscriber::fmt::layer())
        .init();

    let database_url = std::env::var("DATABASE_URL").expect("DATABASE_URL must be set");
    let pool = PgPoolOptions::new()
        .max_connections(20)
        .connect(&database_url)
        .await
        .expect("failed to connect to database");

    sqlx::migrate!("../../migrations").run(&pool).await
        .expect("database migrations failed");

    let conf   = get_configuration(None).unwrap();
    let addr   = conf.leptos_options.site_addr;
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

async fn shutdown_signal() {
    tokio::signal::ctrl_c().await.ok();
}
```

**Step 6** — `app/src/error.rs` (same `AppError` as `project-leptos-axum`)
**Step 7** — `.env.example`, `.gitignore`, `rust-toolchain.toml`
**Step 8** (conditional) — chain `module-auth`
**Step 9** (conditional) — chain `module-background-jobs`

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

- `resolver = "2"` at workspace root — mandatory for cross-crate feature unification.
- `[[workspace.metadata.leptos]]` (array-of-tables double-brackets) — single-bracket `[workspace.metadata.leptos]` silently fails.
- `frontend` crate is `cdylib` only; no binary entry point in this crate.
- `server` crate holds the `[[bin]]` entry; `app` is `rlib` only.
- All versions defined in `[workspace.dependencies]`; member `Cargo.toml` files use `{ workspace = true }`.
- `migrations/` lives at workspace root; `server/src/main.rs` references it with `../../migrations`.
- `sqlx prepare --workspace` applies across all crates with `query!` macros.

---

## Templates / Skeletons

Full workspace `Cargo.toml` in Phase 6 Step 1.
Full per-crate `Cargo.toml` in Steps 2-4.
Full `server/src/main.rs` in Step 5.

---

## Verification Hooks

- `hooks/post-rs-fmt` — runs `rustfmt` after each `.rs` file is written.
- `hooks/stop-gate` — blocks session close without quality-gates invocation.

Post-scaffold verification:
```bash
cargo build --workspace 2>&1 | grep '^error' | head -20
cargo leptos build 2>&1 | grep '^error' | head -20
```

---

## Anti-Patterns Prevented

| Anti-pattern                                           | Prevention                                    |
|--------------------------------------------------------|-----------------------------------------------|
| `[workspace.metadata.leptos]` (single-bracket)         | Template uses `[[double-brackets]]`            |
| `frontend` importing `sqlx` or `axum`                  | `frontend/Cargo.toml` has no server deps       |
| `resolver = "1"` causing feature leakage               | Root Cargo.toml always sets `resolver = "2"` |
| Members not inheriting from workspace deps             | All members use `{ workspace = true }`         |
| `migrations/` path mismatch in server main.rs          | `../../migrations` path verified at generation |
| `:id` path syntax in Axum 0.8                          | Template uses `{id}` throughout               |
| `Extension<T>` for app state                           | `provide_context` + `State<T>` pattern only    |
