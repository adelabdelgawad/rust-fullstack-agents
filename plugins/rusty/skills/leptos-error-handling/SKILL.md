---
name: leptos-error-handling
description: Define AppError enums with FromServerFnError, map sqlx errors, implement IntoResponse for Axum, and use ErrorBoundary in views. Auto-triggers when adding error types, handling server fn errors, or wiring ErrorBoundary components.
---

# Leptos Error Handling

## When to Use

Invoke before:
- Adding or modifying the `AppError` enum.
- Writing `#[server]` fn error mapping (sqlx, auth, validation).
- Adding `impl IntoResponse for AppError` for Axum handlers.
- Wrapping fallible view code in `<ErrorBoundary>`.
- Adding a new error variant that needs HTTP status code mapping.

## Core Patterns

### Pattern 1 — AppError Enum

The domain error enum must be `Clone + Serialize + Deserialize` to cross the server fn boundary. Implement `FromServerFnError` with the `JsonEncoding` encoder to control the serialization format.

```rust
use leptos::prelude::*;
use serde::{Deserialize, Serialize};
use server_fn::error::{FromServerFnError, ServerFnErrorErr};
use server_fn::codec::JsonEncoding;
use thiserror::Error;

#[derive(Debug, Clone, Serialize, Deserialize, Error)]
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

impl FromServerFnError for AppError {
    type Encoder = JsonEncoding;

    fn from_server_fn_error(e: ServerFnErrorErr) -> Self {
        tracing::error!("unhandled server fn error: {e:?}");
        AppError::Internal
    }
}
```

Anti-pattern — deriving `thiserror::Error` without `Serialize + Deserialize`:
```rust
// BAD: AppError without Serialize crosses the server fn boundary as a string blob;
//      client receives opaque "Server Error" instead of typed error variants
#[derive(Debug, Error)]
pub enum AppError {
    #[error("not found")] NotFound,
    // missing: #[derive(Serialize, Deserialize)]
}
// CORRECT: always derive Serialize, Deserialize alongside thiserror::Error
```

### Pattern 2 — SQLx Error Mapping

Never leak `sqlx::Error` strings to callers. Map at the boundary: `RowNotFound` → `NotFound`; all others → `Internal` + log the underlying error.

```rust
use sqlx::Error as SqlxError;

pub fn map_sqlx_error(err: SqlxError) -> AppError {
    match err {
        SqlxError::RowNotFound => AppError::NotFound,
        SqlxError::Database(db_err) => {
            // PostgreSQL unique violation = 23505
            if db_err.code().as_deref() == Some("23505") {
                let constraint = db_err.constraint().unwrap_or("unknown").to_owned();
                AppError::Conflict(constraint)
            } else {
                tracing::error!("database error: {:?}", db_err);
                AppError::Internal
            }
        }
        err => {
            tracing::error!("sqlx error: {:?}", err);
            AppError::Internal
        }
    }
}

// Usage in a server fn:
#[server]
pub async fn get_post(id: i64) -> Result<Post, AppError> {
    let pool = expect_context::<sqlx::PgPool>();
    sqlx::query_as!(Post, "SELECT * FROM posts WHERE id = $1", id)
        .fetch_one(&pool)
        .await
        .map_err(map_sqlx_error)
}
```

Anti-pattern — calling `.map_err(|_| AppError::Internal)` everywhere:
```rust
// BAD: loses RowNotFound → callers get 500 Internal instead of 404 NotFound
.fetch_one(&pool)
.await
.map_err(|_| AppError::Internal)?;
// CORRECT: use map_sqlx_error() which routes RowNotFound → AppError::NotFound
```

### Pattern 3 — Axum IntoResponse for HTTP Status Codes

Plain Axum handlers (webhooks, OAuth, REST API) need `AppError` mapped to HTTP responses. Each variant maps to the appropriate `StatusCode` + JSON error body.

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
            AppError::NotFound      => (StatusCode::NOT_FOUND, self.to_string()),
            AppError::Forbidden     => (StatusCode::FORBIDDEN, self.to_string()),
            AppError::Conflict(msg) => (StatusCode::CONFLICT, msg.clone()),
            AppError::Validation(msg) => (StatusCode::UNPROCESSABLE_ENTITY, msg.clone()),
            AppError::Internal      => {
                // Do NOT include internal details in the response body
                (StatusCode::INTERNAL_SERVER_ERROR, "internal server error".to_owned())
            }
        };

        (status, Json(json!({ "error": message }))).into_response()
    }
}
```

Anti-pattern — leaking internal error details in the 500 body:
```rust
// BAD: exposes database schema, query text, or stack info to clients
AppError::Internal => (StatusCode::INTERNAL_SERVER_ERROR,
    Json(json!({ "error": format!("{:?}", err) }))).into_response()
// CORRECT: return a generic message; log the detail server-side with tracing::error!
```

### Pattern 4 — ErrorBoundary in Views

`<ErrorBoundary fallback=...>` catches `Err` variants returned from reactive closures inside it. Place it around data-loading sections that can fail.

```rust
#[component]
pub fn PostPage(id: i64) -> impl IntoView {
    let post = Resource::new(
        move || id,
        |id| async move { get_post(id).await },
    );

    view! {
        <ErrorBoundary fallback=move |errors| view! {
            <div class="error-container">
                {move || errors.get().into_iter().map(|(_, e)| view! {
                    <p class="error">{e.to_string()}</p>
                }).collect_view()}
            </div>
        }>
            <Suspense fallback=|| view! { <p>"Loading..."</p> }>
                {move || post.get().map(|result| {
                    // Result<Post, AppError> — Err is caught by ErrorBoundary
                    result.map(|p| view! {
                        <article>
                            <h1>{p.title}</h1>
                            <div inner_html=p.body />
                        </article>
                    })
                })}
            </Suspense>
        </ErrorBoundary>
    }
}
```

Anti-pattern — `unwrap()` on Resource result inside view:
```rust
// BAD: panics when server fn returns Err; crashes SSR response
{move || post.get().map(|r| r.unwrap())}  // ← unwrap in view
// CORRECT: use ErrorBoundary + return Result<View, AppError> from the closure
```

### Pattern 5 — Validation Error Pattern

Validation errors should be variant `AppError::Validation(String)` — never a generic Internal. Client receives a 422 with a human-readable message.

```rust
pub fn validate_post_input(title: &str, body: &str) -> Result<(), AppError> {
    if title.trim().is_empty() {
        return Err(AppError::Validation("title cannot be empty".into()));
    }
    if title.len() > 200 {
        return Err(AppError::Validation(format!("title too long: {} chars (max 200)", title.len())));
    }
    if body.trim().is_empty() {
        return Err(AppError::Validation("body cannot be empty".into()));
    }
    Ok(())
}

#[server]
pub async fn create_post(title: String, body: String) -> Result<i64, AppError> {
    validate_post_input(&title, &body)?;
    // ... insert to DB
    Ok(42)
}
```

## Anti-Patterns to Block

- `sqlx::Error` in server fn `Err` variant → map with `map_sqlx_error`; never expose raw sqlx errors.
- `.map_err(|_| AppError::Internal)` that swallows `RowNotFound` → use full match to preserve `NotFound`.
- `AppError` without `Serialize + Deserialize` → derive both; otherwise client receives opaque error blob.
- `unwrap()` or `expect()` in any view closure → wrap with `<ErrorBoundary>`; return `Result` from the closure.
- Internal error details in HTTP 500 response body → log with `tracing::error!`; return generic message to client.
- Missing `impl IntoResponse for AppError` when AppError is used in Axum handlers → required for non-server-fn handlers.
- `AppError::Internal` used for input validation failures → use `AppError::Validation(msg)` for 422 status.

## Verification Hooks

```bash
# Detect unwrap/expect in view closures and server fn bodies
grep -rn -E '\.unwrap\(\)|\.expect\(' src/ | grep -v 'test\|#\[cfg\|//'

# Detect sqlx::Error escaping the server fn boundary
grep -rn 'Result<.*sqlx::Error\|-> sqlx::Error' src/

# Detect AppError missing Serialize or Deserialize
grep -rn 'enum AppError' src/ -A2 | grep -v 'Serialize\|Deserialize'

# Confirm FromServerFnError is implemented
grep -rn 'impl FromServerFnError' src/

# Confirm IntoResponse is implemented for AppError
grep -rn 'impl IntoResponse for AppError' src/

# Detect .map_err(|_| AppError::Internal) (swallows RowNotFound)
grep -rn 'map_err(|_| AppError::Internal)' src/
```

## References

- https://book.leptos.dev/server/28_errors.html (§15 server fn errors)
- https://docs.rs/server_fn/latest/server_fn/error/trait.FromServerFnError.html
- https://docs.rs/thiserror/latest/thiserror/ (thiserror 2.x)
- https://docs.rs/leptos/latest/leptos/struct.ErrorBoundary.html
- https://docs.rs/axum/latest/axum/response/trait.IntoResponse.html
