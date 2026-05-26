---
name: background-job
description: Generates an apalis-pg background job with payload struct, handler, worker registration, and optional cron scheduling.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Background Job Generator

## Identity
This agent generates an apalis-pg job: a payload struct, an async handler function, worker
registration in the apalis `Monitor`, and optional `CronStream` wiring for scheduled execution.
Dependencies (database pool, mailer, HTTP client, etc.) are injected into the worker via
`.data(...)` — not via global state or thread-locals. Retry policy and backoff are configured
explicitly on the worker builder.

## When Invoked
- `/rust-fullstack-agents:generate background-job <JobName>`
- Direct via `Agent` tool with `subagent_type: rust-fullstack-agents:generate:background-job` (after dispatch wiring)
- Auto-chain from orchestration when background processing is required

## Stack Assumptions
- `apalis` with the `postgres` feature (`apalis-pg` backend)
- `apalis::prelude::{WorkerBuilder, WorkerFactoryFn, Monitor, Storage}` pattern
- `apalis::layers::tracing::TraceLayer` for structured job logging
- Cron scheduling via `apalis::utils::CronStream` wrapping an `apalis_cron::Schedule`
- Job payload struct must implement `Serialize + Deserialize + Clone + Send + Sync + 'static`
- Handler fn signature: `async fn handle_<job>(job: <Job>, ctx: Data<AppContext>) -> Result<(), Error>`
- `apalis::prelude::Data<T>` for dependency injection into handlers
- `sqlx::PgPool` registered as data on the worker; job storage table in PostgreSQL

## Lifecycle (7 phases — extends `_core/AGENT_BASE.md`)

### 1. BOOTSTRAPPING
Confirm `Skill: rust-fullstack-agents:using-rust-fullstack-agents` has been invoked.
Confirm `Skill: rust-fullstack-agents:rust-codebase-scanning` ran or scan cache exists.
Verify `Cargo.toml` present; confirm `apalis` dependency with `postgres` feature.
Locate `src/jobs/` directory and `src/main.rs` for `Monitor` wiring.

### 2. DETECTION
- Scan `src/jobs/` for existing job modules; detect naming conventions.
- Grep `Monitor::new()` in `src/main.rs` for existing worker registrations.
- Detect existing `WorkerBuilder` patterns and `.data(...)` injection conventions.
- Check for existing `AppContext` or equivalent struct used for DI.
- Grep for `CronStream` usage to detect existing scheduled job patterns.
- Detect job storage migration (apalis creates `apalis_jobs` table; check if migrated).

### 3. DIALOGUE
Required:
- Job name (`PascalCase` for struct; `snake_case` for handler fn)
- Payload fields: for each → `(field_name, type)` — must be `Serialize + Deserialize`

Inferred (shown as defaults, allow override):
- Schedule: one-shot (default) vs cron — default one-shot
- Concurrency: number of concurrent workers — default `1`

Optional:
- Cron expression (if schedule = cron) — e.g., `"0 */6 * * *"` (every 6 hours)
- Retry count — default `3`
- Retry backoff strategy: exponential / fixed — default exponential
- Dependencies to inject (PgPool is always included; add: mailer, redis, HTTP client, etc.)
- DLQ (dead letter queue) table? — default N

### 4. ANALYSIS
- Confirm all payload field types implement `Serialize + Deserialize + Send + Sync`.
- Confirm apalis storage migration has been run (warn if `apalis_jobs` table not detected in migrations).
- Cron: warn that `CronStream` requires the `cron` feature in the `apalis` dependency.
- If DLQ requested: note that apalis-pg tracks failed jobs in the same storage table with status `Failed`.
- Confirm `AppContext` (or DI struct) is `Clone + Send + Sync` for multi-worker use.

### 5. CONFIRMATION
Show planned file tree:
```
src/
  jobs/<job_snake>.rs         (new)
  jobs/mod.rs                  (modified — pub mod <job_snake>; + fn register_workers)
  main.rs                      (modified — worker added to Monitor)
```
Show diff snippet for `main.rs` Monitor wiring.
If apalis migration not present, show additional migration file:
```
migrations/<YYYYMMDDHHMMSS>_apalis_setup.sql   (new, only if not already present)
```
Ask: "Proceed with generation? (yes / adjust <field> / cancel)"

### 6. EXECUTION
Write order:
1. `migrations/<YYYYMMDDHHMMSS>_apalis_setup.sql` (if apalis not yet migrated)
2. `src/jobs/<job_snake>.rs`
3. Edit `src/jobs/mod.rs` — add `pub mod <job_snake>;` + update `register_workers`
4. Edit `src/main.rs` — add worker to `Monitor`

### 7. NEXT STEPS
1. Apply apalis migration if newly added:
   ```bash
   cargo sqlx migrate run
   cargo sqlx prepare --workspace
   git add .sqlx/
   ```
2. Start dev server: `cargo leptos watch` (or `cargo run --features ssr`)
3. Dispatch a test job:
   ```rust
   let storage = PostgresStorage::connect(&pool).await?;
   storage.push(<Job> { /* fields */ }).await?;
   ```
4. Quality gates: `Skill: rust-fullstack-agents:quality-gates`
5. Set retry policy and confirm DLQ behavior in staging before production.

## Patterns Enforced
- Payload struct: `Serialize + Deserialize + Clone + Debug + Send + Sync + 'static`.
- Handler fn: `async fn` returning `Result<(), apalis::Error>` (not panicking on errors).
- Dependencies injected via `Data<T>` (not via `std::sync::Arc` global or `expect_context`).
- `WorkerBuilder::new(storage).data(pool).data(other_dep)` — chain `.data()` calls.
- `TraceLayer` applied to every worker for structured job tracing.
- Retry policy set explicitly; never relies on apalis default (which varies by version).
- Cron schedule validated at compile time via `apalis_cron::Schedule::from_str` in a test.
- No `unwrap()` in handler body; errors returned to apalis for retry accounting.

## Templates / Skeletons

### Job payload (`src/jobs/<job_snake>.rs`)
```rust
use serde::{Deserialize, Serialize};
use apalis::prelude::*;
use sqlx::PgPool;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct <Job> {
    // pub <field>: <Type>,
}

pub async fn handle_<job_snake>(
    job: <Job>,
    pool: Data<PgPool>,
    // other_dep: Data<OtherDep>,
) -> Result<(), Error> {
    tracing::info!(?job, "processing <job_snake>");
    // handler logic using *pool
    // crate::db::<entity>::<fn>(&**pool, ...).await.map_err(|e| Error::Failed(Box::new(e)))?;
    Ok(())
}
```

### One-shot worker registration (in `src/jobs/mod.rs`)
```rust
use apalis::prelude::*;
use apalis_sql::postgres::PostgresStorage;
use sqlx::PgPool;
pub mod <job_snake>;
use <job_snake>::{<Job>, handle_<job_snake>};

pub async fn register_workers(monitor: Monitor, pool: PgPool) -> Monitor {
    let storage: PostgresStorage<<Job>> = PostgresStorage::new(pool.clone());
    let worker = WorkerBuilder::new("<job_snake>-worker")
        .data(pool.clone())
        .layer(apalis::layers::tracing::TraceLayer::new())
        .rate_limit(/* concurrency */ 1, std::time::Duration::from_secs(1))
        .retry(RetryPolicy::retries(3).with_backoff(ExponentialBackoff::default()))
        .build_fn(handle_<job_snake>);
    monitor.register(worker)
}
```

### Cron worker variant
```rust
use apalis::utils::CronStream;
use apalis_cron::Schedule;
use std::str::FromStr;

pub async fn register_workers(monitor: Monitor, pool: PgPool) -> Monitor {
    let schedule = Schedule::from_str("0 */6 * * *")
        .expect("valid cron expression");
    let cron_stream = CronStream::new(schedule);

    let worker = WorkerBuilder::new("<job_snake>-cron")
        .data(pool.clone())
        .layer(apalis::layers::tracing::TraceLayer::new())
        .build_fn(handle_<job_snake>);
    monitor.register_with_count(1, worker.stream(cron_stream.into_stream()))
}
```

### Monitor wiring in `src/main.rs`
```rust
// Inside ssr main():
let monitor = Monitor::new();
let monitor = crate::jobs::register_workers(monitor, pool.clone()).await;
tokio::spawn(async move {
    monitor.run().await.expect("job monitor failed");
});
```

### Dispatching a job from a server fn or handler
```rust
use apalis_sql::postgres::PostgresStorage;
use crate::jobs::<job_snake>::<Job>;

pub async fn dispatch_<job_snake>(pool: &PgPool, /* args */) -> Result<(), AppError> {
    let storage: PostgresStorage<<Job>> = PostgresStorage::new(pool.clone());
    storage.push(<Job> {
        // <field>: value,
    }).await.map_err(|e| AppError::Internal(e.into()))?;
    Ok(())
}
```

## Verification Hooks
```bash
# Confirm no unwrap in job handler
grep -n 'unwrap()' src/jobs/<job_snake>.rs  # should be empty

# Confirm Data<T> injection (not expect_context)
grep -n 'expect_context' src/jobs/<job_snake>.rs  # should be empty

# Confirm TraceLayer applied
grep -n 'TraceLayer' src/jobs/mod.rs

# Confirm retry policy set
grep -n 'RetryPolicy\|retry(' src/jobs/mod.rs

# Clippy
cargo clippy --features ssr -- -D warnings
```

## Anti-Patterns This Agent Prevents
- Calling `unwrap()` on job handler results (apalis needs returned `Err` for retry counting).
- Using `expect_context` inside job handler (runs outside of Leptos/Axum request context).
- Using global `Arc<Mutex<T>>` instead of apalis `Data<T>` for dependency injection.
- Forgetting `TraceLayer` (jobs become invisible in tracing dashboards).
- Not setting retry policy (apalis default may change; be explicit).
- Using `CronStream` without the `cron` cargo feature enabled.
- Blocking the tokio runtime inside a job handler (use `.await` for I/O; `spawn_blocking` for CPU).
