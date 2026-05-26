---
name: sqlx-pool
description: Configure and share PgPool correctly — pool options, connection limits, Send-safety rules, sharing via Axum State and Leptos context, and sub-state extraction with FromRef. Auto-triggers when initializing a database pool or passing it to handlers or server functions.
---

# SQLx Pool

## When to Use

Invoke before:
- Creating a `PgPool` at application startup.
- Sharing a pool with Axum handlers via `State<PgPool>` or `AppState`.
- Sharing a pool with Leptos server functions via `provide_context`.
- Deciding between `PgPool`, `PgConnection`, and `PoolConnection<Postgres>`.
- Configuring pool size, timeouts, or connection health checks.

## Core Patterns

### Pattern 1 — Pool Construction with PgPoolOptions

```rust
use sqlx::postgres::PgPoolOptions;
use std::time::Duration;

pub async fn create_pool(database_url: &str) -> sqlx::Result<sqlx::PgPool> {
    PgPoolOptions::new()
        .max_connections(20)          // upper bound; default is 10
        .min_connections(2)           // keep warm; default is 0
        .acquire_timeout(Duration::from_secs(5))  // fail fast on pool exhaustion
        .idle_timeout(Duration::from_secs(600))   // reclaim idle connections (10 min)
        .max_lifetime(Duration::from_secs(1800))  // recycle connections (30 min)
        .test_before_acquire(true)    // ping before handing out; catches dead connections
        .connect(database_url)
        .await
}
```

`PgPool` is `Send + Sync + Clone` — it is an `Arc` internally. Cloning is cheap; pass by clone,
not by reference, where ownership is needed.

### Pattern 2 — Sharing via Axum State

`PgPool` as a top-level state item:

```rust
#[derive(Clone)]
struct AppState {
    pool: PgPool,
    config: Arc<Config>,
}

async fn list_users(State(pool): State<PgPool>) -> Result<Json<Vec<User>>, AppError> {
    let users = User::list(&pool).await?;
    Ok(Json(users))
}

let app = Router::new()
    .route("/users", get(list_users))
    .with_state(AppState { pool: pool.clone(), config });
```

`FromRef` for sub-state extraction — extract `PgPool` directly without carrying `AppState`:

```rust
use axum::extract::FromRef;

#[derive(Clone, FromRef)]
struct AppState {
    pool: PgPool,          // State<PgPool> in handler extracts this via FromRef
    jwt_secret: String,    // State<String> in handler extracts this
}

// Handler extracts PgPool directly — no need to destructure AppState
async fn create_user(
    State(pool): State<PgPool>,
    Json(req): Json<CreateUserRequest>,
) -> Result<impl IntoResponse, AppError> {
    // ...
}
```

### Pattern 3 — Sharing via Leptos Context (Server Functions)

In a Leptos + Axum project, provide the pool in context so server fns can access it without
passing it through every call site:

```rust
// main.rs / server setup
use leptos_axum::LeptosRoutes;

let app = Router::new()
    .leptos_routes_with_context(
        &leptos_options,
        routes,
        move || {
            provide_context(pool.clone());
            provide_context(config.clone());
        },
        shell,
    )
    .with_state(leptos_options);
```

```rust
// In any #[server] function
#[server]
pub async fn list_users_server() -> Result<Vec<User>, ServerFnError> {
    let pool = expect_context::<PgPool>();
    User::list(&pool).await.map_err(|e| ServerFnError::new(e.to_string()))
}
```

### Pattern 4 — Connection Types and Send Safety

| Type | Send? | Use for |
|---|---|---|
| `PgPool` | Yes | App state, server fns, handlers — always prefer |
| `PoolConnection<Postgres>` | Yes (when acquired) | Explicit connection hold across awaits |
| `PgConnection` | No (`!Send`) | Tests, CLI tools, single-threaded contexts only |

**Do NOT hold a `PgConnection` across `.await` points in an async context** — Tokio's
multi-threaded runtime requires `Send`. Use `PgPool` or `PoolConnection<Postgres>`.

```rust
// GOOD: use PgPool directly in async handlers
async fn handler(State(pool): State<PgPool>) -> impl IntoResponse {
    let users = sqlx::query_as!(User, "SELECT * FROM users").fetch_all(&pool).await.unwrap();
    Json(users)
}

// GOOD: acquire PoolConnection for explicit connection hold (e.g., long transactions)
async fn handler_with_conn(State(pool): State<PgPool>) -> impl IntoResponse {
    let mut conn: sqlx::pool::PoolConnection<sqlx::Postgres> = pool.acquire().await.unwrap();
    // conn is Send — safe across .await
    sqlx::query!("...").execute(&mut *conn).await.unwrap();
}

// BAD: PgConnection is !Send — cannot be held across .await in multi-threaded runtime
async fn bad_handler() -> impl IntoResponse {
    let mut conn = PgConnection::connect("...").await.unwrap(); // ← !Send
    sqlx::query!("...").execute(&mut conn).await.unwrap();      // ← may panic at runtime
}
```

### Pattern 5 — Environment Configuration

```rust
// Load from environment with a fallback for local dev
let database_url = std::env::var("DATABASE_URL")
    .unwrap_or_else(|_| "postgres://postgres:postgres@localhost/myapp".to_string());

let pool = create_pool(&database_url).await
    .expect("failed to create database pool");
```

For production, prefer `dotenvy` or a secret manager. Never hardcode credentials.

```rust
// Using dotenvy for dev
dotenvy::dotenv().ok(); // silently ignore missing .env in production
let database_url = std::env::var("DATABASE_URL")?;
```

### Pattern 6 — Health Check Endpoint

```rust
async fn health_check(State(pool): State<PgPool>) -> impl IntoResponse {
    match sqlx::query("SELECT 1").execute(&pool).await {
        Ok(_)  => StatusCode::OK,
        Err(e) => {
            tracing::error!("DB health check failed: {e}");
            StatusCode::SERVICE_UNAVAILABLE
        }
    }
}
```

## Anti-Patterns to Block

- Using `PgConnection` (`!Send`) in async handlers or server functions — fails at runtime on
  multi-threaded Tokio; always use `PgPool` or `PoolConnection<Postgres>`.
- Passing `&PgPool` through every function instead of using `State`/`provide_context` →
  use Axum `State<PgPool>` or Leptos `expect_context::<PgPool>()`.
- `max_connections` set too high without considering Postgres `max_connections` limit →
  Postgres default is 100; leave headroom for admin connections (set app pool to ≤80).
- `test_before_acquire(false)` (the default) on pools with a firewall/LB that drops idle
  connections silently → set to `true` when idle connections may be dropped mid-pool.
- `min_connections(0)` for latency-sensitive apps → at least 2 prevents cold-start latency
  on first request after idle.
- Calling `pool.close().await` at shutdown without draining in-flight queries → let Axum
  graceful shutdown complete before closing pool; pool close blocks until all connections
  return.
- Leaking the `DATABASE_URL` in logs or error messages → log only the host portion.

## Verification Hooks

```bash
# Detect PgConnection used directly in async handlers (should be PgPool)
grep -rn 'PgConnection::connect\|let.*: PgConnection' src/ | grep -v '#\[cfg(test)\]\|test'

# Detect pool not using .test_before_acquire(true) in production config
grep -rn 'PgPoolOptions::new' src/ | grep -v 'test_before_acquire'

# Detect max_connections not set (defaults to 10 — may be too low)
grep -rn 'PgPoolOptions::new' src/ | grep -v 'max_connections'

# Detect DATABASE_URL logged or printed
grep -rn 'DATABASE_URL\|database_url' src/ | grep 'println!\|tracing::info!\|log::info!'

# Confirm provide_context includes PgPool in Leptos setup
grep -rn 'provide_context' src/ | grep -v 'PgPool\|pool'
```

## References

- https://docs.rs/sqlx/latest/sqlx/pool/struct.PoolOptions.html
- https://docs.rs/sqlx/latest/sqlx/struct.Pool.html
- https://docs.rs/axum/latest/axum/extract/struct.FromRef.html
- https://docs.rs/leptos/latest/leptos/fn.provide_context.html
