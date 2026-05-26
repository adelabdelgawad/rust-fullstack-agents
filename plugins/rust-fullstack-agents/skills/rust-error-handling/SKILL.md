---
name: rust-error-handling
description: Define, map, and propagate errors in Rust+Leptos+Axum+SQLx projects using thiserror, anyhow, IntoResponse, and FromServerFnError. Trigger keywords: error, AppError, thiserror, anyhow, Result, unwrap, propagate, 500, 404, 422.
---

# Rust Error Handling

## When to Use

- When generating any new domain module, server fn, or Axum handler that can fail.
- When receiving a compile error about missing `From` impls or `?` operator incompatibility.
- When a handler returns a raw `String` error or leaks internal details to the HTTP response.
- When wiring a new error type into the Leptos server fn error chain.
- NOT for panics in tests — `unwrap()` is acceptable in `#[cfg(test)]` blocks.

---

## Core Patterns

### 1. Domain Error Enum (`thiserror` 2.x)

Place in `src/error.rs` (or per-module `src/domain/error.rs`). This is the single source
of truth for all fallible states in the application.

```rust
// src/error.rs
use thiserror::Error;

#[derive(Error, Debug)]
pub enum AppError {
    #[error("not found")]
    NotFound,

    #[error("forbidden")]
    Forbidden,

    #[error("conflict on {0}")]
    Conflict(String),

    #[error("validation: {0}")]
    Validation(String),

    #[error("db error")]
    Db(#[from] sqlx::Error),

    #[error("internal")]
    Internal,
}
```

`#[from]` auto-generates `impl From<sqlx::Error> for AppError`, enabling `?` at every
SQLx call site without an explicit `.map_err(AppError::Db)`.

Use `#[source]` (instead of `#[from]`) when you want to chain cause info without
generating `From<T>`:

```rust
#[error("mailer failed")]
Mailer(#[source] lettre::transport::smtp::Error),
```

### 2. HTTP Mapping via `IntoResponse`

Wire once in `src/error.rs`; never map errors inside individual handlers.

```rust
use axum::{
    http::StatusCode,
    response::{IntoResponse, Response},
    Json,
};
use serde_json::json;

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        let (status, message) = match &self {
            AppError::NotFound      => (StatusCode::NOT_FOUND, "not found"),
            AppError::Forbidden     => (StatusCode::FORBIDDEN, "forbidden"),
            AppError::Conflict(_)   => (StatusCode::CONFLICT, "conflict"),
            AppError::Validation(m) => (StatusCode::UNPROCESSABLE_ENTITY, m.as_str()),
            AppError::Db(_)
            | AppError::Internal    => {
                tracing::error!(error = ?self, "internal error");
                (StatusCode::INTERNAL_SERVER_ERROR, "internal server error")
            }
        };
        (status, Json(json!({ "error": message }))).into_response()
    }
}
```

**Rule**: never leak `sqlx::Error` or stack traces to the client body. Log via
`tracing::error!` before mapping to 500.

### 3. Server Fn Mapping via `FromServerFnError`

Leptos server fns return `Result<T, ServerFnError>` by default. To use `AppError` directly:

```rust
use leptos::server_fn::error::FromServerFnError;

impl FromServerFnError for AppError {
    fn from_server_fn_error(e: ServerFnError) -> Self {
        tracing::error!("server fn error: {e:?}");
        AppError::Internal
    }
}
```

Now every `#[server]` fn can return `Result<T, AppError>` without boilerplate conversion.
Wire this impl once; it applies to all server fns in the crate.

### 4. `anyhow` — Application Glue Only

`anyhow` is reserved for `main.rs`, CLI binaries, and one-shot startup code where
collecting heterogeneous errors is more valuable than typed dispatch.

```rust
// main.rs
use anyhow::{Context, Result};

#[tokio::main]
async fn main() -> Result<()> {
    let cfg = Config::from_env().context("failed to load config")?;
    let pool = PgPool::connect(&cfg.database_url)
        .await
        .with_context(|| format!("cannot connect to {}", &cfg.database_url))?;
    // ...
    Ok(())
}
```

**Convention** (community): "thiserror for libraries, anyhow for applications." This is
widely endorsed by both crate maintainers but is a community convention, not a language
rule. In a Leptos app the boundary is: `AppError` (thiserror) for all domain + handler
code; `anyhow::Result` only in `main.rs` startup / migration runner / CLI.

### 5. Handler Usage Pattern

```rust
// src/routes/users.rs
use axum::{extract::{Path, State}, Json};
use crate::{db::UserRepo, error::AppError, models::UserDto};

pub async fn get_user(
    State(repo): State<UserRepo>,
    Path(id): Path<uuid::Uuid>,
) -> Result<Json<UserDto>, AppError> {
    let user = repo.find_by_id(id).await?;   // sqlx::Error → AppError::Db via #[from]
    let user = user.ok_or(AppError::NotFound)?;
    Ok(Json(UserDto::from(user)))
}
```

### 6. Validation Helper

For request body validation, map `validator::ValidationErrors` into `AppError::Validation`:

```rust
use validator::Validate;

pub fn validated<T: Validate>(val: T) -> Result<T, AppError> {
    val.validate()
        .map_err(|e| AppError::Validation(e.to_string()))?;
    Ok(val)
}
```

---

## Anti-Patterns to Block

- **Raw `String` error returns from server fns**: `Err("not found".to_string())`.
  Use `Err(AppError::NotFound)` instead.

- **`.unwrap()` or `.expect()` inside `#[server]` bodies**: panics cross the SSR/WASM
  boundary badly. Replace with `?` + an `AppError` variant.

- **Leaking internal error details to client**:
  BAD: `(500, self.to_string()).into_response()`
  GOOD: log internally, return generic "internal server error" string.

- **`anyhow` in handler or domain modules**: `anyhow::Error` is not `IntoResponse`.
  Domain code must use `AppError`.

- **Per-handler `map_err` repetition**: if the same `map_err` appears more than twice,
  add a `#[from]` variant or a helper function.

- **`Box<dyn std::error::Error>` as return type**: loses type information needed for HTTP
  status mapping.

- **`unwrap_or_default()` swallowing errors silently**: this hides root causes. Use `?`
  or log and return a typed error.

---

## Verification Hooks

### Hook 1 — No unwrap/expect in server fns
```bash
grep -rn -A50 '#\[server\]' src/ \
  | grep -E '\.unwrap\(\)|\.expect\(' \
  | grep -v '//'
```
**Fails when**: any match is found outside a comment.
**Remediation**: replace with `?` and the appropriate `AppError` variant.

### Hook 2 — No raw String errors from server fns
```bash
grep -rn 'Result<.*String>' src/ \
  | grep -v '//' \
  | grep -v 'test'
```
**Fails when**: server fn signatures return `Result<T, String>`.
**Remediation**: replace `String` with `AppError`.

### Hook 3 — anyhow not imported in non-main modules
```bash
grep -rn 'use anyhow' src/ | grep -v 'src/main.rs' | grep -v 'src/bin/'
```
**Fails when**: `anyhow` appears in domain or handler modules.
**Remediation**: switch to `AppError`; move `anyhow` usage to `main.rs`.

### Hook 4 — Internal errors logged before responding
```bash
grep -rn 'INTERNAL_SERVER_ERROR' src/ | grep -v 'tracing::'
```
**Fails when**: a 500 response is constructed without a tracing log call nearby.
**Remediation**: add `tracing::error!(error = ?self, "internal error");` before the
500 mapping in `IntoResponse`.

---

## References

- `quality-gates` — Step 2 (clippy) will catch `unwrap_used` lint; step 7 catches
  `unwrap()` in `#[server]` bodies directly.
- `batch-error-resolution` — for handling cascading `From` / type-mismatch errors after
  adding a new `AppError` variant.
- `dto-domain` — `AppError::Validation` pairs with the domain `TryFrom` pattern.
- [thiserror crate docs](https://docs.rs/thiserror)
- [anyhow crate docs](https://docs.rs/anyhow)
- [axum `IntoResponse` docs](https://docs.rs/axum/latest/axum/response/trait.IntoResponse.html)
