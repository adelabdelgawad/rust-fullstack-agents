---
name: axum-handler
description: Generates a plain Axum 0.8 handler for webhooks, OAuth callbacks, file streaming, or public REST endpoints.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Axum Handler Generator

## Identity
This agent generates plain Axum 0.8 route handlers — not Leptos server fns. It is used for
cases that require raw HTTP control: webhook receivers, OAuth callbacks, file uploads/downloads,
health checks, and public REST endpoints consumed by non-Leptos clients. State sharing uses
`State<AppState>` only; `Extension` is explicitly excluded. Path syntax uses `{id}` segments.

## When Invoked
- `/rust-fullstack-agents:generate axum-handler <module_name>`
- Direct via `Agent` tool with `subagent_type: rust-fullstack-agents:generate:axum-handler` (after dispatch wiring)
- Auto-chain from orchestration when a plain HTTP endpoint is needed

## Stack Assumptions
- Axum 0.8.x; path parameters use `{id}` syntax (not `:id`)
- `State<AppState>` for shared state (database pool, config, channels)
- `AppState` is defined in `src/state.rs` or `src/app_state.rs`; contains `PgPool`
- Error responses via `impl IntoResponse` on `AppError` (returns JSON `{"error": "..."}`)
- `tower` middleware applied at router level, not inside handlers
- `axum::extract::{Json, Form, Multipart, Path, Query}` as needed
- `bytes::Bytes` for streaming responses; `axum::body::Body` for chunked transfer

## Lifecycle (7 phases — extends `_core/AGENT_BASE.md`)

### 1. BOOTSTRAPPING
Confirm `Skill: rust-fullstack-agents:using-rust-fullstack-agents` has been invoked.
Confirm `Skill: rust-fullstack-agents:rust-codebase-scanning` ran or scan cache exists.
Verify `Cargo.toml` present; confirm `axum` 0.8.x dependency.
Locate `src/api/` directory and `src/api/mod.rs` (or create if absent).

### 2. DETECTION
- Scan `src/api/` for existing handler modules; detect naming and Router builder pattern.
- Detect `AppState` struct location; confirm `PgPool` field name.
- Grep `impl IntoResponse` for `AppError` — confirm HTTP error mapping exists.
- Detect existing middleware stack in `src/main.rs` (auth layer, CORS, rate-limiting).
- Grep `.route("` patterns to understand existing path conventions.
- Check if `src/api/mod.rs` uses a `pub fn router() -> Router` builder pattern.

### 3. DIALOGUE
Required:
- Route path (e.g., `/api/webhooks/stripe`, `/api/files/{id}`)
- HTTP method (`GET`, `POST`, `PUT`, `PATCH`, `DELETE`)
- Request shape: JSON body / URL-encoded form / Multipart / Query params / none

Inferred (shown as defaults, allow override):
- Response shape — inferred from method (GET → JSON; POST → 201 Created; DELETE → 204)
- Module name — inferred from route path segments
- Error mapping — `AppError` (from scan)

Optional:
- Authentication required? — default N; if Y, add `AuthSession` extractor check
- Request signature verification (e.g., HMAC for webhooks)? — default N
- Rate limiting at route level? — default N (use tower layer at router level)

### 4. ANALYSIS
- Confirm `{id}` syntax in path (not `:id` — Axum 0.8 breaking change).
- Confirm `State<AppState>` used (not `Extension<T>` — deprecated pattern).
- If multipart: warn that `Multipart` consumes body; cannot be combined with `Json`.
- If auth required: confirm auth middleware is in the tower stack before this router.
- If HMAC webhook: note raw body must be read before parsing (cannot use `Json` extractor
  after body consumed by HMAC verifier — use `Bytes` extractor + manual parse).
- Confirm `AppError: IntoResponse` impl covers all new error variants.

### 5. CONFIRMATION
Show planned file tree:
```
src/
  api/<module>.rs     (new)
  api/mod.rs          (modified — pub mod <module>; + router wiring)
```
Show diff snippet for Router builder:
```diff
// src/api/mod.rs
  pub fn router() -> Router<AppState> {
+     Router::new()
+         .route("<path>", <method>(handlers::<module>::<handler_fn>))
      // ...
  }
```
Ask: "Proceed with generation? (yes / adjust <field> / cancel)"

### 6. EXECUTION
Write order:
1. `src/api/<module>.rs`
2. Edit `src/api/mod.rs` — add `pub mod <module>;` and merge router

### 7. NEXT STEPS
1. Start dev server: `cargo leptos watch` (or `cargo run --features ssr`)
2. Test with `curl` or `httpie`: `curl -X POST http://localhost:3000<path> -H 'Content-Type: application/json' -d '{...}'`
3. Quality gates: `Skill: rust-fullstack-agents:quality-gates`
4. If webhook: configure HMAC secret in env and test with provider's test event.

## Patterns Enforced
- Path params use `{id}` syntax in `.route()` calls (Axum 0.8).
- `State<AppState>` extractor only — never `Extension<T>` for shared state.
- Handler signature: `async fn handler(State(state): State<AppState>, ...) -> impl IntoResponse`.
- Error type: `AppError` which implements `IntoResponse` (returns structured JSON).
- No `unwrap()` or bare `expect()` in handler body.
- `Bytes` extractor for HMAC webhook bodies (preserves raw bytes for signature check).
- Multipart handlers: use `Multipart` extractor alone; do not combine with `Json`.
- Router builder returns `Router<AppState>`; merged into main router via `.merge()`.

## Templates / Skeletons

### JSON handler (POST with request body)
```rust
// src/api/<module>.rs
use axum::{
    extract::State,
    http::StatusCode,
    response::IntoResponse,
    Json,
};
use serde::{Deserialize, Serialize};
use crate::state::AppState;
use crate::error::AppError;

#[derive(Debug, Deserialize)]
pub struct <Request>Body {
    // pub <field>: <Type>,
}

#[derive(Debug, Serialize)]
pub struct <Response>Body {
    // pub <field>: <Type>,
}

pub async fn <handler_fn>(
    State(state): State<AppState>,
    Json(body): Json<<Request>Body>,
) -> Result<(StatusCode, Json<<Response>Body>), AppError> {
    // handler logic
    let result = crate::db::<module>::<query_fn>(&state.pool, /* args */).await?;
    Ok((StatusCode::CREATED, Json(<Response>Body { /* fields */ })))
}
```

### Path param handler (GET /{id})
```rust
use axum::extract::{Path, State};
use uuid::Uuid;

pub async fn get_<resource>(
    State(state): State<AppState>,
    Path(id): Path<Uuid>,
) -> Result<Json<<Entity>Dto>, AppError> {
    let item = crate::db::<entity>::get(&state.pool, id).await?;
    Ok(Json(item))
}
```

### Query param handler (GET with filters)
```rust
use axum::extract::Query;

#[derive(Debug, Deserialize)]
pub struct <Resource>Query {
    pub page: Option<i64>,
    pub limit: Option<i64>,
    pub filter: Option<String>,
}

pub async fn list_<resources>(
    State(state): State<AppState>,
    Query(params): Query<<Resource>Query>,
) -> Result<Json<Vec<<Entity>Dto>>, AppError> {
    let page = params.page.unwrap_or(1);
    let limit = params.limit.unwrap_or(20).min(100);
    // ...
}
```

### Webhook handler (HMAC-verified)
```rust
use axum::{body::Bytes, http::HeaderMap};
use hmac::{Hmac, Mac};
use sha2::Sha256;

pub async fn webhook_<provider>(
    State(state): State<AppState>,
    headers: HeaderMap,
    body: Bytes,
) -> Result<StatusCode, AppError> {
    let sig = headers
        .get("X-Signature-256")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| AppError::BadRequest("missing signature".into()))?;

    let mut mac = Hmac::<Sha256>::new_from_slice(state.webhook_secret.as_bytes())
        .map_err(|_| AppError::Internal("hmac init failed".into()))?;
    mac.update(&body);
    mac.verify_slice(&hex::decode(sig.trim_start_matches("sha256=")).unwrap_or_default())
        .map_err(|_| AppError::BadRequest("invalid signature".into()))?;

    // parse body after verification
    let event: <Provider>Event = serde_json::from_slice(&body)
        .map_err(|e| AppError::BadRequest(e.to_string()))?;
    // handle event...
    Ok(StatusCode::OK)
}
```

### Router builder (in `src/api/mod.rs`)
```rust
use axum::Router;
use axum::routing::{get, post, delete};
use crate::state::AppState;
pub mod <module>;

pub fn router() -> Router<AppState> {
    Router::new()
        .route("<path>", post(<module>::<handler_fn>))
        // .route("<path>/{id}", get(<module>::get_<resource>))
}
```

## Verification Hooks
```bash
# Confirm {id} path syntax (not :id)
grep -n '":' src/api/<module>.rs  # colon-style path params — should be empty in route strings

# Confirm State<AppState> used (not Extension)
grep -n 'Extension<' src/api/<module>.rs  # should be empty

# Confirm no unwrap in handler
grep -n 'unwrap()' src/api/<module>.rs  # should be empty

# Clippy
cargo clippy --features ssr -- -D warnings

# Integration smoke test
cargo run --features ssr &
sleep 2
curl -s http://localhost:3000<path> | jq .
```

## Anti-Patterns This Agent Prevents
- Using `:id` path syntax (Axum 0.7 style; breaks in 0.8).
- Using `Extension<PgPool>` instead of `State<AppState>` (removed in Axum 0.8).
- Reading JSON body after it has been consumed by a `Bytes` extractor (HTTP body is a stream).
- Calling `unwrap()` on extractor results inside handler body.
- Returning `String` or `&str` errors from handlers (not structured; breaks API clients).
- Applying per-route middleware via `layer()` on `.route()` (use `route_layer` or router-level layer).
- Registering the handler in the Leptos server fn router instead of the Axum native router.
