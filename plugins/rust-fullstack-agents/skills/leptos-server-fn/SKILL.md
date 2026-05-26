---
name: leptos-server-fn
description: Write Leptos #[server] functions with correct encoding, extractor usage, response manipulation, and Send bounds. Auto-triggers when adding or editing #[server] fns, choosing between server fns vs Axum handlers, or debugging 500 errors from server fn calls.
---

# Leptos Server Fn

## When to Use

Invoke before:
- Adding any `#[server]` function.
- Choosing between a server fn and a plain Axum handler.
- Accessing request data (headers, session, query params) inside a server fn.
- Setting response headers, cookies, or status codes from a server fn.
- Debugging "server fn not found", 500 errors, or `Send` bound failures.

## Core Patterns

### Pattern 1 — Basic Server Fn Shape

`#[server]` creates an isomorphic function: server-side runs the body; client-side is replaced by an HTTP POST to `/api/<fn_name>` (or configured `server-fn-prefix`). Args and return must be `Serialize + Deserialize`. The future must be `Send`.

```rust
use leptos::prelude::*;
use serde::{Deserialize, Serialize};
use crate::error::AppError;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CreatePostInput {
    pub title: String,
    pub body: String,
}

#[server]
pub async fn create_post(input: CreatePostInput) -> Result<i64, AppError> {
    use crate::db::pool;
    let pool = expect_context::<sqlx::PgPool>();

    let id = sqlx::query_scalar!(
        "INSERT INTO posts (title, body) VALUES ($1, $2) RETURNING id",
        input.title,
        input.body,
    )
    .fetch_one(&pool)
    .await
    .map_err(|_| AppError::Internal)?;

    Ok(id)
}
```

Anti-pattern — returning `sqlx::Error` directly:
```rust
// BAD: sqlx::Error is not Serialize → compile error + leaks internals
#[server]
pub async fn get_user(id: i64) -> Result<User, sqlx::Error> { ... }
// CORRECT: map to AppError; never expose sqlx::Error across the boundary
```

### Pattern 2 — Encoding Selection

Default encoding is POST + `serde_qs` form body + JSON response. Override with the `encoding` attribute. CBOR and MessagePack reduce payload size for large structs.

```rust
use server_fn::codec::{Cbor, PostUrl, GetUrl};

// Default: PostUrl with JSON response (serde_qs args + JSON body)
#[server]
pub async fn default_fn(name: String) -> Result<String, AppError> { Ok(name) }

// CBOR: compact binary, good for large nested structs
#[server(encoding = "Cbor")]
pub async fn get_report(params: ReportParams) -> Result<ReportData, AppError> {
    // ...
    Ok(ReportData::default())
}

// GET: cacheable, URL-encoded query params
#[server(encoding = "GetUrl")]
pub async fn search_products(query: String, limit: u32) -> Result<Vec<Product>, AppError> {
    // ...
    Ok(vec![])
}
```

Anti-pattern — choosing GET encoding for mutations:
```rust
// BAD: GET server fns must be idempotent; mutating state via GET breaks HTTP semantics
//      and CSRF protections
#[server(encoding = "GetUrl")]
pub async fn delete_post(id: i64) -> Result<(), AppError> { ... }  // ← mutation via GET
// CORRECT: use default POST encoding for mutations
```

### Pattern 3 — Extractors and Context

Access HTTP request data via `leptos_axum::extract` inside the server fn body. Access application state (DB pool, auth session, etc.) via `expect_context::<T>()` — state must be provided via `leptos_routes_with_context` at startup.

```rust
use leptos_axum::{extract, redirect};
use axum::http::HeaderMap;
use axum_extra::extract::cookie::CookieJar;

#[server]
pub async fn get_current_user() -> Result<Option<User>, AppError> {
    // Extract request headers
    let headers = extract::<HeaderMap>().await?;

    // Extract cookies
    let jar = extract::<CookieJar>().await?;
    let session_id = jar.get("session_id").map(|c| c.value().to_owned());

    // Access state provided via leptos_routes_with_context
    let pool = expect_context::<sqlx::PgPool>();
    let auth = expect_context::<AuthState>();

    let user = auth.get_user(&pool, session_id.as_deref()).await
        .map_err(|_| AppError::Internal)?;
    Ok(user)
}
```

Anti-pattern — accessing `std::env::var` inside server fn for secrets:
```rust
// BAD: works but bypasses the DI pattern; untestable and not mocked in tests
#[server]
pub async fn send_email(to: String) -> Result<(), AppError> {
    let key = std::env::var("SMTP_KEY").unwrap();  // ← not injectable
    // CORRECT: inject via expect_context::<SmtpClient>() from app state
}
```

### Pattern 4 — Response Manipulation

Use `expect_context::<ResponseOptions>()` to set status codes and headers. Use `leptos_axum::redirect` for server-side redirects (works without JS as a real 302; with JS as client nav).

```rust
use leptos_axum::{redirect, ResponseOptions};
use axum::http::{header::SET_COOKIE, StatusCode};

#[server]
pub async fn login(username: String, password: String) -> Result<(), AppError> {
    let pool = expect_context::<sqlx::PgPool>();
    let user = verify_credentials(&pool, &username, &password).await
        .map_err(|_| AppError::Forbidden)?;

    // Set a session cookie in the response
    let resp = expect_context::<ResponseOptions>();
    resp.insert_header(
        SET_COOKIE,
        format!("session={}; HttpOnly; Secure; SameSite=Lax; Path=/", user.session_token)
            .parse()
            .unwrap(),
    );

    // Redirect to dashboard (302 without JS, client nav with JS)
    redirect("/dashboard");
    Ok(())
}

#[server]
pub async fn create_resource_handler(input: CreateInput) -> Result<ResourceId, AppError> {
    let id = insert_to_db(input).await?;

    // Set 201 Created status
    let resp = expect_context::<ResponseOptions>();
    resp.set_status(StatusCode::CREATED);

    Ok(ResourceId { id })
}
```

Anti-pattern — using `axum::response::Redirect` from inside a server fn:
```rust
// BAD: axum's Redirect does not interop with the client-side nav in Leptos
// CORRECT: use leptos_axum::redirect("/path")
```

### Pattern 5 — Send Bound and Non-Send Types

Server fn futures must be `Send` (Tokio multi-threaded). Never hold `Rc`, `RefCell`, raw connection objects, or non-Send guards across `.await` points.

```rust
// CORRECT: acquire a connection, use it, drop before .await of another non-Send op
#[server]
pub async fn process_order(order_id: i64) -> Result<(), AppError> {
    let pool = expect_context::<sqlx::PgPool>();

    // PgPool is Send; individual PgConnection from begin() also Send via sqlx
    let mut tx = pool.begin().await.map_err(|_| AppError::Internal)?;
    sqlx::query!("UPDATE orders SET status='processing' WHERE id=$1", order_id)
        .execute(&mut *tx)
        .await
        .map_err(|_| AppError::Internal)?;
    tx.commit().await.map_err(|_| AppError::Internal)?;

    Ok(())
}
```

Anti-pattern — `Rc` or `RefCell` across await:
```rust
// BAD: Rc is !Send — compiler error in a server fn future
#[server]
pub async fn bad_fn() -> Result<(), AppError> {
    let data = Rc::new(vec![1, 2, 3]);
    some_async_op().await;   // ← Rc still live here → future is !Send → compile error
    let _d = data;
    Ok(())
}
// CORRECT: use Arc instead of Rc; drop non-Send values before .await
```

## When Server Fn vs Plain Axum Handler

| Use server fn | Use plain Axum handler |
|---|---|
| UI-driven mutations (behind ActionForm) | Webhooks (Stripe, GitHub) |
| Data loading for a Resource | OAuth callbacks |
| Form submissions with progressive enhancement | File uploads with custom streaming |
| Typed, SSR-friendly API calls | Public REST API consumed by third parties |
| Anything that needs leptos_axum::redirect | Custom middleware / response types |

## Anti-Patterns to Block

- Server fn args or return type not `Serialize + Deserialize` → compile error; derive both traits.
- `unwrap()` or `expect()` inside `#[server]` body → replace with `?` + `AppError` variant.
- `sqlx::Error` or any non-AppError type in the return `Err` variant → map to `AppError` before returning.
- Holding `Rc`, `RefCell`, or raw non-Send guards across `.await` → use `Arc` or drop before awaiting.
- GET encoding for mutations → use POST (default) for any mutation.
- `std::env::var` inside server fn for runtime secrets → inject via `expect_context`.
- `leptos_axum::redirect` replaced with `axum::response::Redirect` → only `leptos_axum::redirect` works in both JS and no-JS modes.
- Server fn used as a webhook endpoint → use a plain Axum handler; webhooks need custom headers and payload validation.

## Verification Hooks

```bash
# Detect unwrap/expect inside #[server] bodies
grep -rn -A50 '#\[server\]' src/ | grep -E '\.unwrap\(\)|\.expect\(' | grep -v '//'

# Detect direct sqlx::Error in server fn return types
grep -rn 'Result<.*sqlx::Error' src/

# Detect non-Send types held across await (Rc, RefCell heuristic)
grep -rn 'Rc::new\|RefCell::new' src/ | grep -v '// @non-server'

# Confirm server fn prefix matches cargo-leptos config
grep -rn 'server-fn-prefix\|server_fn_prefix' Cargo.toml

# Build SSR to catch Send bound failures
cargo check --no-default-features --features=ssr 2>&1 | grep -A5 'Send\|server'
```

## References

- https://book.leptos.dev/server/25_server_functions.html (§15.1 Server functions)
- https://book.leptos.dev/server/26_extractors.html (§15.2 Extractors)
- https://book.leptos.dev/server/27_responses.html (§15.3 Responses)
- https://docs.rs/leptos/latest/leptos/attr.server.html
- https://docs.rs/leptos_axum/latest/leptos_axum/fn.extract.html
- https://docs.rs/server_fn/latest/server_fn/codec/index.html
