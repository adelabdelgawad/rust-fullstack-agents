---
name: module-background-jobs
description: Installs an apalis Postgres-backed job queue with a Monitor worker setup, optional cron jobs, and a Health placeholder job registration.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# module-background-jobs — Background Jobs Scaffold

## Identity

Adds a background job processing layer to an existing Leptos+Axum project using apalis with a
Postgres backend. Creates: `src/jobs/mod.rs` with job type definitions, a `Monitor` worker
setup, a `Health` placeholder job (useful for liveness checks), and injects worker startup
into `main.rs`. Optionally adds cron-style scheduled jobs via `apalis-cron`.

Can be chained automatically from `project-leptos-axum` (if jobs=Y) or invoked standalone.

---

## When Invoked

- User runs `project-leptos-axum` / `project-leptos-workspace` with jobs=Y.
- User says "add background jobs" or "add a job queue".
- Invoked standalone: `/rust-fullstack-agents:scaffold module-background-jobs`.

---

## Stack Assumptions

| Dependency     | Version   | Features                                               |
|----------------|-----------|--------------------------------------------------------|
| apalis         | 0.6.x     | features: postgres, retry, tokio-comp                  |
| apalis-cron    | 0.6.x     | (only if cron=Y)                                       |
| sqlx           | 0.9.x     | Already present from project scaffold                   |
| tokio          | 1.x       | features: full — already present                       |

All apalis dependencies are placed under the `ssr` feature gate (no WASM exposure).

Apalis Postgres backend requires a `jobs` schema / table created by
`apalis_sql::migrate()` at startup — no manual migration file needed.

---

## Lifecycle

### Phase 1 — BOOTSTRAPPING

1. Confirm `using-rust-fullstack-agents` invoked.
2. Confirm `rust-codebase-scanning` ran.
3. Confirm a `PgPool` is already constructed in `main.rs`:
   ```bash
   grep -n 'PgPool\|PgPoolOptions' src/main.rs 2>/dev/null || \
     grep -rn 'PgPool\|PgPoolOptions' server/src/main.rs 2>/dev/null
   ```
4. Check for existing apalis installation:
   ```bash
   grep -E 'apalis' Cargo.toml || grep -rE 'apalis' */Cargo.toml 2>/dev/null
   ```

### Phase 2 — DETECTION

```bash
# Detect existing jobs module
[ -d src/jobs ] && echo "src/jobs/ already exists"

# Detect main.rs location
find . -name 'main.rs' -path '*/src/main.rs' | grep -v target

# Detect existing Monitor usage
grep -rn 'Monitor::new\|WorkerBuilder\|WorkerFactoryBuilder' src/

# Detect existing cron usage
grep -rn 'apalis_cron\|CronWorker\|Schedule::new' src/
```

### Phase 3 — DIALOGUE

```
Installing background jobs scaffold.

  Include cron-style scheduled jobs?
  > [y/N]  [OPTIONAL, default: N]
  (Adds apalis-cron dependency; generates a placeholder cron job struct)

  Worker concurrency (concurrent tasks per job type):
  > [OPTIONAL, default: 5]

  Job retry policy (max_attempts):
  > [OPTIONAL, default: 3]

  Add dead-letter queue table for failed jobs?
  > [y/N]  [OPTIONAL, default: N]
  (Generates a migration to capture permanently failed jobs)
```

### Phase 4 — ANALYSIS

1. Confirm `sqlx` features include `postgres` and `migrate`.
2. Confirm `tokio` with `features = ["full"]` is present (required by apalis runtime).
3. Warn that `apalis_sql::migrate()` will run at startup and create job tables in the connected DB.
4. If cron=Y: confirm `apalis-cron` version is compatible with `apalis` version selected.

### Phase 5 — CONFIRMATION

```
New files:
  src/jobs/mod.rs            (Monitor setup + job type registration)
  src/jobs/health.rs         (Health job definition + processor)
  src/jobs/cron.rs           (if cron=Y — scheduled job definitions)

Modified files:
  Cargo.toml
  +  apalis = { version = "0.6", features = ["postgres","retry","tokio-comp"], optional = true }
  +  apalis-cron = { version = "0.6", optional = true }   (if cron=Y)
  (added under [features] ssr = [...])

  src/lib.rs (or app/src/lib.rs)
  +  pub mod jobs;

  src/main.rs (or server/src/main.rs)
  +  apalis migration + Monitor startup (tokio::spawn)

REMINDER: apalis_sql::migrate() creates job tables in Postgres at startup.
No manual migration file is needed for the job queue itself.
```

Ask: "Proceed? (yes / adjust <field> / cancel)"

### Phase 6 — EXECUTION

**Step 1 — `src/jobs/health.rs`**

```rust
use apalis::prelude::*;
use serde::{Deserialize, Serialize};
use tracing::info;

/// Health check job — sent on startup to confirm the queue is processing.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HealthJob {
    pub message: String,
}

/// Process a HealthJob. Returns Ok(()) to mark the job as complete.
pub async fn process_health(job: HealthJob, _ctx: JobContext) -> Result<(), apalis::prelude::Error> {
    info!("health job processed: {}", job.message);
    Ok(())
}
```

**Step 2 — `src/jobs/cron.rs`** (only if cron=Y)

```rust
use apalis::prelude::*;
use apalis_cron::Schedule;
use serde::{Deserialize, Serialize};
use std::str::FromStr;
use tracing::info;

/// Placeholder cron job — runs every minute by default.
/// Change the cron expression passed to Schedule::from_str().
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct ScheduledCleanup;

pub fn cleanup_schedule() -> Schedule {
    // Runs at minute 0 of every hour.
    Schedule::from_str("0 * * * *").expect("invalid cron expression")
}

pub async fn process_cleanup(
    _job: ScheduledCleanup,
    _ctx: JobContext,
) -> Result<(), apalis::prelude::Error> {
    info!("scheduled cleanup job executed");
    // TODO: implement cleanup logic
    Ok(())
}
```

**Step 3 — `src/jobs/mod.rs`**

```rust
pub mod health;
#[cfg(feature = "cron")]
pub mod cron;

pub use health::{process_health, HealthJob};
#[cfg(feature = "cron")]
pub use cron::{cleanup_schedule, process_cleanup, ScheduledCleanup};

use apalis::prelude::*;
use apalis_sql::postgres::PostgresStorage;
use sqlx::PgPool;

/// Build and return the background job Monitor.
/// Caller is responsible for spawning this on a dedicated tokio task.
///
/// # Example
/// ```rust
/// let monitor = build_monitor(pool.clone()).await?;
/// tokio::spawn(monitor.run());
/// ```
pub async fn build_monitor(pool: PgPool) -> Result<Monitor, apalis_sql::SqlError> {
    // Migrate creates the apalis job tables if they don't exist.
    apalis_sql::migrate::<PostgresStorage<HealthJob>>(&pool).await?;

    let health_storage = PostgresStorage::<HealthJob>::new(pool.clone());

    let monitor = Monitor::new()
        .register(
            WorkerBuilder::new("health-worker")
                .concurrency(5)
                .backend(health_storage)
                .build_fn(process_health),
        );

    Ok(monitor)
}
```

**Step 4 — `main.rs` injection (Edit tool)**

```rust
// After pool setup, before axum::serve:
use crate::jobs::build_monitor;

let monitor = build_monitor(pool.clone()).await
    .expect("failed to build job monitor");
tokio::spawn(async move {
    monitor.run().await;
});

// Enqueue a health job to verify the queue is operational:
use apalis_sql::postgres::PostgresStorage;
use crate::jobs::HealthJob;
let mut health_storage = PostgresStorage::<HealthJob>::new(pool.clone());
health_storage.push(HealthJob { message: "startup-check".to_string() }).await
    .expect("failed to enqueue health job");
```

**Step 5** — Update `Cargo.toml` ssr features (Edit tool).
**Step 6** — Add `pub mod jobs;` to `src/lib.rs` (Edit tool).

### Phase 7 — NEXT STEPS

```
1. Start dev server (Monitor runs inside the same process):
     cargo leptos watch

2. Verify health job processed:
     Check logs for: "health job processed: startup-check"

3. Add application-specific jobs:
   a. Create src/jobs/<job_name>.rs with job struct + processor fn.
   b. Register it in build_monitor() in src/jobs/mod.rs.
   c. Run: cargo sqlx prepare --workspace && git add .sqlx/

4. Review retry policy and dead-letter handling.

5. Run quality gates:
     Invoke: Skill: rust-fullstack-agents:quality-gates
```

---

## Patterns Enforced

- `apalis_sql::migrate()` called at startup — job tables created automatically, no manual SQL required.
- All job types implement `Serialize + Deserialize` (required by apalis Postgres storage).
- `Monitor` is spawned on a separate `tokio::spawn` task — does not block the Axum server.
- All apalis code gated under `ssr` feature — no WASM compilation.
- `process_*` functions return `Result<(), apalis::prelude::Error>` — failed jobs are retried.
- Cron expressions are validated at startup via `Schedule::from_str(...).expect(...)`.
- Worker concurrency is explicit in `WorkerBuilder::new(...).concurrency(N)`.

---

## Templates / Skeletons

Full `health.rs` job definition in Phase 6 Step 1.
Full `cron.rs` cron job scaffold in Phase 6 Step 2.
Full `mod.rs` Monitor builder in Phase 6 Step 3.
Full `main.rs` injection snippet in Phase 6 Step 4.

---

## Verification Hooks

- `hooks/post-rs-fmt` — runs `rustfmt` after each `.rs` write.
- `hooks/stop-gate` — blocks session end without quality-gates.

Post-generation check:
```bash
cargo build --features ssr 2>&1 | grep '^error' | head -20
```

---

## Anti-Patterns Prevented

| Anti-pattern                                          | Prevention                                              |
|-------------------------------------------------------|---------------------------------------------------------|
| Job processing blocking the Axum server thread        | Monitor spawned in dedicated `tokio::spawn` task        |
| Job struct without Serialize/Deserialize              | Generated stubs always derive both                       |
| Manual creation of apalis job tables                  | `apalis_sql::migrate()` handles it at startup           |
| Unlimited retry loops for failing jobs                | `max_attempts` set via `WorkerBuilder` retry policy     |
| Apalis code compiled into WASM                        | All job code behind `ssr` feature gate                  |
| Cron expression validated only at runtime             | `Schedule::from_str(...).expect(...)` panics at startup |
| Missing job health check                              | `HealthJob` always enqueued at startup                  |
