---
name: axum-handler
description: Write Axum 0.8 handlers with correct path syntax, extractor ordering, state injection, and IntoResponse error handling. Auto-triggers when adding routes, extractors, or handler functions in an Axum 0.8 project.
---

# Axum Handler

## When to Use

Invoke before:
- Defining any new `Router::route(...)` call.
- Adding or reordering handler function parameters (extractors).
- Using path parameters, wildcards, or query strings.
- Implementing `IntoResponse` for a custom error type.
- Switching from `Extension<T>` to `State<T>` for app state.
- Writing custom extractors via `FromRequestParts` or `FromRequest`.

## Core Patterns

### Pattern 1 — Path Syntax (0.8 — BREAKING CHANGE)

Axum 0.8 uses `{name}` brace syntax. Colon syntax (`:name`, `*rest`) **panics at runtime**.

```rust
// GOOD: 0.8 syntax
Router::new()
    .route("/users/{id}", get(get_user))
    .route("/files/{*filepath}", get(get_file))  // wildcard — no leading slash in capture
    .route("/health", get(health_check));

// BAD: 0.8 panics on colon/star syntax
Router::new()
    .route("/users/:id", get(get_user))     // ← PANIC
    .route("/files/*filepath", get(get_file)); // ← PANIC
```

Wildcard capture change — `{*filepath}` matching `/foo.js` yields `foo.js` (no leading slash):

```rust
async fn get_file(Path(filepath): Path<String>) -> impl IntoResponse {
    // filepath = "foo.js", NOT "/foo.js"
    // Guard against path traversal — filepath never starts with '/'
    tracing::debug!("Serving: {filepath}");
}
```

### Pattern 2 — State Injection

Use `State<T>` (compile-time checked, cheap clone) for app state. Use `Extension<T>` only for
per-request data inserted by middleware (runtime-checked; missing → 500).

```rust
#[derive(Clone)]
struct AppState {
    pool: PgPool,
    config: Arc<AppConfig>,
}

// Sub-state extraction via FromRef — avoids cloning the whole AppState
#[derive(Clone, FromRef)]
struct AppState {
    pool: PgPool,
    jwt_secret: String,
}

async fn list_users(State(pool): State<PgPool>) -> impl IntoResponse {
    // Extracts PgPool directly from AppState via FromRef
}

let app = Router::new()
    .route("/users", get(list_users))
    .with_state(AppState { pool, jwt_secret });
```

### Pattern 3 — Extractor Ordering

Rules:
1. `State<T>` and `FromRequestParts` extractors: any position.
2. Body-consuming (`FromRequest`) extractors — `Json<T>`, `Form<T>`, `Bytes`, `String`,
   `Multipart`: **MUST be last**.
3. `Multipart` always last; default body limit is 2 MB.

```rust
// GOOD: State + Path first, Json last (body)
async fn create_user(
    State(pool): State<PgPool>,
    Path(org_id): Path<Uuid>,
    Json(payload): Json<CreateUserRequest>,
) -> Result<impl IntoResponse, AppError> {
    // ...
}

// BAD: Json before Path — compiles but wrong convention; will break if order matters
async fn bad_handler(
    Json(payload): Json<CreateUserRequest>,  // ← body extractor not last
    Path(id): Path<Uuid>,
) -> Result<impl IntoResponse, AppError> { /* ... */ }
```

### Pattern 4 — Custom Error Type (IntoResponse)

The canonical pattern from axum `examples/error-handling`. Never return `String` errors.

```rust
#[derive(Debug, thiserror::Error)]
pub enum AppError {
    #[error("not found")]
    NotFound,
    #[error("conflict: {0}")]
    Conflict(String),
    #[error("validation: {0}")]
    Validation(String),
    #[error("unauthorized")]
    Unauthorized,
    #[error("internal error")]
    Internal,
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        let (status, message) = match &self {
            AppError::NotFound       => (StatusCode::NOT_FOUND, self.to_string()),
            AppError::Conflict(_)   => (StatusCode::CONFLICT, self.to_string()),
            AppError::Validation(_) => (StatusCode::UNPROCESSABLE_ENTITY, self.to_string()),
            AppError::Unauthorized  => (StatusCode::UNAUTHORIZED, self.to_string()),
            AppError::Internal      => {
                tracing::error!("internal error: {:?}", self);
                (StatusCode::INTERNAL_SERVER_ERROR, "internal error".to_string())
            }
        };
        (status, Json(serde_json::json!({ "error": message }))).into_response()
    }
}
```

### Pattern 5 — Router Composition

```rust
fn api_router() -> Router<AppState> {
    Router::new()
        .route("/users",     get(list_users).post(create_user))
        .route("/users/{id}", get(get_user).put(update_user).delete(delete_user))
        .route_layer(middleware::from_fn_with_state(/* auth */))
        // route_layer: unmatched paths return 404 (not 401) — correct for auth
}

let app = Router::new()
    .nest("/api/v1", api_router())
    .merge(health_router())
    .layer(TraceLayer::new_for_http())   // applies to ALL routes + fallback
    .fallback(handler_404)
    .with_state(state);
```

### Pattern 6 — Custom Extractors

`FromRequestParts` (no body consumption — composable, any position):

```rust
struct AuthUser(UserId);

#[async_trait]
impl<S> FromRequestParts<S> for AuthUser
where
    S: Send + Sync,
{
    type Rejection = AppError;

    async fn from_request_parts(parts: &mut Parts, _state: &S) -> Result<Self, AppError> {
        let TypedHeader(Authorization(bearer)) = parts
            .extract::<TypedHeader<Authorization<Bearer>>>()
            .await
            .map_err(|_| AppError::Unauthorized)?;
        let user_id = validate_token(bearer.token()).map_err(|_| AppError::Unauthorized)?;
        Ok(AuthUser(user_id))
    }
}
```

`FromRequest` (body-consuming — must be last arg, only one allowed):

```rust
struct ValidatedJson<T>(T);

#[async_trait]
impl<T, S> FromRequest<S> for ValidatedJson<T>
where
    T: DeserializeOwned + Validate,
    S: Send + Sync,
{
    type Rejection = AppError;

    async fn from_request(req: Request, state: &S) -> Result<Self, AppError> {
        let Json(value) = Json::<T>::from_request(req, state)
            .await
            .map_err(|_| AppError::Validation("invalid JSON".into()))?;
        value.validate().map_err(|e| AppError::Validation(e.to_string()))?;
        Ok(ValidatedJson(value))
    }
}
```

### Pattern 7 — TypedHeader (moved in 0.8)

`TypedHeader` is now in `axum-extra`:

```toml
axum-extra = { version = "0.10", features = ["typed-header"] }
```

```rust
use axum_extra::TypedHeader;
use headers::Authorization;
// NOT: use axum::TypedHeader  ← compile error in 0.8
```

## Anti-Patterns to Block

- Using `:id` or `*rest` path syntax → replace with `{id}` / `{*rest}` (causes runtime panic in 0.8).
- `Router::without_v07_checks()` in generated code → do not emit; always use `{name}` form.
- Assuming `{*wildcard}` capture includes a leading slash → it does NOT in 0.8 (was changed).
- Body-consuming extractor (`Json`, `Form`, `Bytes`, `Multipart`) not in the last position.
- More than one body-consuming extractor per handler → compile error.
- `Extension<T>` for app-wide state → use `State<T>` + `with_state()`; `Extension` for per-request only.
- Returning `String` or `&str` as error type → implement `IntoResponse` for a typed `AppError`.
- Using `Router::layer` for auth middleware → use `route_layer`; `layer` applies to fallbacks and
  returns 401/403 on unmatched paths instead of 404.
- Importing `axum::TypedHeader` → it was moved to `axum-extra::TypedHeader` in 0.8.
- Handler not `Sync` → all handlers must be `Sync` in Axum 0.8.

## Verification Hooks

```bash
# Detect old colon-style path syntax (panics in 0.8)
grep -rn '"/:' src/ | grep -v '//'
grep -rn '"/.*:\w' src/ | grep 'route\|nest' | grep -v '//'

# Detect wildcard star syntax (panics in 0.8)
grep -rn '"\/\*' src/ | grep -v '//'

# Detect Extension<T> used as app state (should be State<T>)
grep -rn 'Extension<' src/ | grep -v 'insert\|get\|// @per-request'

# Detect body extractors not in last position (heuristic)
grep -rn 'Json<\|Form<\|Multipart\|Bytes,' src/ | grep 'async fn'

# Detect old axum::TypedHeader import
grep -rn 'axum::TypedHeader\|use axum::{.*TypedHeader' src/

# Detect Router::without_v07_checks
grep -rn 'without_v07_checks' src/
```

## References

- https://docs.rs/axum/latest/axum/
- https://github.com/tokio-rs/axum/blob/main/CHANGELOG.md (0.8 breaking changes)
- https://docs.rs/axum/latest/axum/extract/index.html (extractor docs)
- https://github.com/tokio-rs/axum/tree/main/examples/error-handling
