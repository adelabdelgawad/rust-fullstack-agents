---
name: background-jobs
description: Schedule and process background jobs in Rust+Leptos+Axum using apalis with a Postgres backend. Trigger keywords: background job, queue, worker, async task, cron, scheduled, apalis, email queue, retry, dead letter.
---

# Background Jobs

## When to Use

- When generating any async work that must run outside the HTTP request cycle (emails,
  report generation, webhooks, cleanup tasks).
- When adding a cron job (nightly cleanup, daily digest, hourly sync).
- When a server fn must enqueue work rather than do it synchronously.
- NOT for sub-millisecond in-process work — use `tokio::spawn` for fire-and-forget tasks
  that don't need persistence or retry.

---

## Core Patterns

### 1. Cargo Dependencies

```toml
# Cargo.toml
[dependencies]
apalis              = { version = "0.6", features = ["postgres", "retry", "tokio-comp"] }
apalis-cron         = "0.6"
serde               = { version = "1", features = ["derive"] }
sqlx                = { version = "0.8", features = ["postgres", "uuid", "chrono", "runtime-tokio"] }
```

No Redis required. Apalis uses the existing Postgres pool.

### 2. Job Struct

Every job is a plain serializable struct. Keep it flat — embed only the IDs and scalar
data needed to reconstruct context inside the worker.

```rust
// src/jobs/send_email.rs
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SendEmail {
    pub to: String,
    pub subject: String,
    pub body: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GenerateReport {
    pub report_id: uuid::Uuid,
    pub requested_by: uuid::Uuid,
}
```

### 3. Job Handler Function

```rust
// src/jobs/send_email.rs (continued)
use apalis::prelude::*;
use crate::mailer::Mailer;

pub async fn send_email_handler(
    job: SendEmail,
    data: Data<Mailer>,
) -> Result<(), Error> {
    data.send(&job.to, &job.subject, &job.body)
        .await
        .map_err(|e| {
            tracing::error!(to = %job.to, error = ?e, "email send failed");
            Error::Failed(Box::new(e))
        })
}
```

`Data<T>` is apalis's DI; inject it via `.data(mailer)` on `WorkerBuilder`.

### 4. Worker Registration in `main.rs`

```rust
use apalis::prelude::*;
use apalis_postgres::PostgresStorage;
use crate::jobs::send_email::{SendEmail, send_email_handler};

// Inside main() after pool creation:
let email_storage: PostgresStorage<SendEmail> =
    PostgresStorage::new(pool.clone());
email_storage.setup().await
    .context("failed to set up email job storage")?;

Monitor::new()
    .register({
        WorkerBuilder::new("send-email")
            .data(mailer.clone())
            .source(email_storage.clone())
            .retry(RetryPolicy::retries(3))
            .build_fn(send_email_handler)
    })
    .run()
    .await?;
```

`setup()` creates the `apalis_jobs` table if it does not exist. Run it before starting
the Monitor.

### 5. Cron Jobs

```rust
use apalis_cron::{CronStream, Schedule};
use std::str::FromStr;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NightlyCleanup;

pub async fn nightly_cleanup_handler(
    _job: NightlyCleanup,
    data: Data<sqlx::PgPool>,
) -> Result<(), Error> {
    sqlx::query!("DELETE FROM expired_tokens WHERE expires_at < now()")
        .execute(&*data)
        .await
        .map_err(|e| Error::Failed(Box::new(e)))?;
    Ok(())
}

// In Monitor registration:
let cron_storage: PostgresStorage<NightlyCleanup> =
    PostgresStorage::new(pool.clone());
cron_storage.setup().await?;

let schedule = Schedule::from_str("0 0 2 * * *")   // daily 02:00
    .expect("valid cron expression");

Monitor::new()
    .register({
        WorkerBuilder::new("nightly-cleanup")
            .data(pool.clone())
            .source(
                CronStream::new(schedule)
                    .pipe_to_storage(cron_storage.clone())
            )
            .build_fn(nightly_cleanup_handler)
    })
    .run()
    .await?;
```

### 6. Dispatching from a Server Fn

Server fns enqueue; workers process. Never process inside a server fn.

```rust
#[server]
pub async fn send_welcome_email(user_id: UserId) -> Result<(), AppError> {
    let pool: sqlx::PgPool = leptos_axum::extract().await?;
    let mut storage: PostgresStorage<SendEmail> =
        PostgresStorage::new(pool.clone());

    let user = crate::users::repo::find_by_id(&pool, user_id).await?
        .ok_or(AppError::NotFound)?;

    storage
        .push(SendEmail {
            to:      user.email,
            subject: "Welcome!".into(),
            body:    "Thanks for signing up.".into(),
        })
        .await
        .map_err(|_| AppError::Internal)?;

    Ok(())
}
```

### 7. Retry and Dead Letter Queue

```rust
// Exponential backoff retry (3 attempts):
.retry(RetryPolicy::retries(3))

// Dead letter queue — separate storage instance:
let dlq_storage: PostgresStorage<SendEmail> =
    PostgresStorage::new(pool.clone());
dlq_storage.setup().await?;

// Attach DLQ to the worker:
WorkerBuilder::new("send-email")
    .data(mailer.clone())
    .source(email_storage.clone())
    .retry(RetryPolicy::retries(3))
    .on_failure(move |job: &SendEmail, _err| {
        let mut dlq = dlq_storage.clone();
        let job = job.clone();
        async move {
            let _ = dlq.push(job).await;
        }
    })
    .build_fn(send_email_handler)
```

### 8. Multiple Workers in One Monitor

```rust
Monitor::new()
    .register(email_worker)
    .register(report_worker)
    .register(cleanup_worker)
    .run()
    .await?;
```

All workers share the same `Monitor`. Run the `Monitor` as a separate `tokio::spawn`
task so it doesn't block the HTTP server from starting:

```rust
let monitor_handle = tokio::spawn(monitor.run());
// Start HTTP server...
// On shutdown: monitor_handle.abort();
```

---

## Anti-Patterns to Block

- **Processing long work inside a server fn**: blocks the HTTP thread pool; causes
  request timeouts. Enqueue via `storage.push(...)` instead.

- **`tokio::spawn` for persistent work**: spawned tasks are lost on restart. Use apalis
  with Postgres storage for durability.

- **Embedding large blobs in job structs**: job rows are stored in Postgres. Pass IDs,
  not file contents or large strings. Fetch data inside the handler.

- **Calling `setup()` inside the handler**: `setup()` is idempotent but slow. Call once
  at startup, not per-request.

- **No retry policy**: omitting `.retry(...)` means transient failures (SMTP timeout,
  DB blip) permanently drop the job.

- **Sharing one `PostgresStorage` instance across job types without type parameters**:
  each job type needs its own `PostgresStorage<JobType>` instance to route correctly.

---

## Verification Hooks

### Hook 1 — No long-running work in server fns
```bash
grep -rn -A20 '#\[server\]' src/ \
  | grep -E 'reqwest::get|lettre::send|tokio::time::sleep|std::thread::sleep'
```
**Fails when**: network I/O or sleep calls appear inside `#[server]` bodies.
**Remediation**: move to a job struct + handler; enqueue from the server fn.

### Hook 2 — setup() called at startup, not per-request
```bash
grep -rn '\.setup()' src/ | grep -v 'main\.rs\|setup\.rs\|startup'
```
**Fails when**: `setup()` is called outside of startup code.
**Remediation**: move to `main.rs` initialization block.

### Hook 3 — Job structs are Serialize + Deserialize
```bash
grep -rn 'pub struct.*{' src/jobs/ | grep -v 'Serialize\|Deserialize'
```
**Fails when**: a struct in `src/jobs/` lacks `Serialize`/`Deserialize` derives.
**Remediation**: add `#[derive(Serialize, Deserialize)]`.

### Hook 4 — Workers registered in Monitor
```bash
grep -n 'Monitor::new()' src/main.rs
```
**Manual check**: every job type defined in `src/jobs/` must have a corresponding
`.register(...)` call on the `Monitor`.

---

## References

- `rust-error-handling` — `AppError::Internal` for storage push failures in server fns.
- `quality-gates` — Step 2 (clippy) will catch unused `Data<T>` injections.
- `batch-error-resolution` — use when adding a new job type triggers cascading type
  errors across storage setup and Monitor registration.
- [apalis docs](https://docs.rs/apalis)
- [apalis-cron docs](https://docs.rs/apalis-cron)
