---
name: auth-session
description: Implement cookie-based authentication and session management in Leptos+Axum using tower-sessions and axum-login. Trigger keywords: auth, login, logout, session, cookie, AuthUser, AuthnBackend, protected route, tower-sessions, axum-login.
---

# Auth / Session

## When to Use

- When generating a login, logout, or registration server fn.
- When adding protected routes or per-page auth context to a Leptos app.
- When wiring `tower-sessions` and `axum-login` into the Axum router in `main.rs`.
- When reviewing any code that reads or writes auth state from the client side.
- NOT for OAuth flows (those extend `AuthnBackend`; this skill covers the session layer
  and credential-based login).

---

## Core Patterns

### 1. Cargo Dependencies

```toml
# Cargo.toml
[dependencies]
tower-sessions = "0.15"
axum-login = "0.18"
tower-sessions-sqlx-store = { version = "*", features = ["postgres"] }
password-auth = "*"       # Argon2 hashing, constant-time verify
```

Versions are the minimum verified compatible set. Pin to exact versions in production
via `Cargo.lock`.

### 2. Domain User Type

Implement `AuthUser` on your domain struct, NOT on the Row struct.

```rust
// src/auth/user.rs
use axum_login::AuthUser;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct User {
    pub id: Uuid,
    pub email: String,
    pub(crate) password_hash: String,
}

impl AuthUser for User {
    type Id = Uuid;

    fn id(&self) -> Uuid {
        self.id
    }

    // Changing the password invalidates all existing sessions.
    fn session_auth_hash(&self) -> &[u8] {
        self.password_hash.as_bytes()
    }
}
```

`session_auth_hash` must return bytes that change when credentials change. The session
layer compares this hash on every request; a hash change forces re-login.

### 3. Auth Backend

```rust
// src/auth/backend.rs
use axum_login::{AuthnBackend, UserId};
use sqlx::PgPool;
use async_trait::async_trait;
use crate::{auth::user::User, error::AppError};

#[derive(Clone, Debug)]
pub struct MyBackend {
    pool: PgPool,
}

impl MyBackend {
    pub fn new(pool: PgPool) -> Self { Self { pool } }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Credentials {
    pub email: String,
    pub password: String,
}

#[async_trait]
impl AuthnBackend for MyBackend {
    type User = User;
    type Credentials = Credentials;
    type Error = AppError;

    async fn authenticate(
        &self,
        creds: Credentials,
    ) -> Result<Option<User>, AppError> {
        let user: Option<User> = sqlx::query_as!(
            User,
            "SELECT id, email, password_hash FROM users WHERE email = $1",
            creds.email
        )
        .fetch_optional(&self.pool)
        .await?;

        let Some(user) = user else { return Ok(None) };

        let verified = password_auth::verify_password(
            creds.password.as_bytes(),
            &user.password_hash,
        )
        .is_ok();

        Ok(verified.then_some(user))
    }

    async fn get_user(
        &self,
        id: &UserId<Self>,
    ) -> Result<Option<User>, AppError> {
        let user = sqlx::query_as!(
            User,
            "SELECT id, email, password_hash FROM users WHERE id = $1",
            id
        )
        .fetch_optional(&self.pool)
        .await?;
        Ok(user)
    }
}
```

### 4. Router Setup in `main.rs`

```rust
use tower_sessions::{Expiry, PostgresStore, SessionManagerLayer};
use tower_sessions::cookie::time::Duration;
use axum_login::AuthManagerLayerBuilder;
use crate::auth::backend::MyBackend;

// Inside main():
let session_store = PostgresStore::new(pool.clone());
session_store.migrate().await.context("session store migration")?;

let session_layer = SessionManagerLayer::new(session_store)
    .with_secure(true)                         // HTTPS only in production
    .with_expiry(Expiry::OnInactivity(Duration::days(7)));

let backend = MyBackend::new(pool.clone());
let auth_layer = AuthManagerLayerBuilder::new(backend, session_layer).build();

let app = Router::new()
    .leptos_routes_with_context(
        &leptos_options,
        routes,
        move || {
            provide_context(pool.clone());
            provide_context(auth_user.clone());   // Option<User> from request
        },
        shell,
    )
    .layer(auth_layer);
```

`with_secure(true)` must be `false` during local HTTP development — toggle via env:
```rust
.with_secure(std::env::var("APP_ENV").as_deref() != Ok("development"))
```

### 5. Login Server Fn

```rust
#[server]
pub async fn login(email: String, password: String) -> Result<(), AppError> {
    use axum_login::AuthSession;
    use crate::auth::backend::{Credentials, MyBackend};

    let mut auth: AuthSession<MyBackend> = leptos_axum::extract().await?;

    let creds = Credentials { email, password };
    let user = auth
        .authenticate(creds)
        .await
        .map_err(|_| AppError::Internal)?
        .ok_or(AppError::Forbidden)?;

    auth.login(&user).await.map_err(|_| AppError::Internal)?;
    leptos_axum::redirect("/dashboard");
    Ok(())
}
```

### 6. Logout Server Fn

```rust
#[server]
pub async fn logout() -> Result<(), AppError> {
    use axum_login::AuthSession;
    use crate::auth::backend::MyBackend;

    let mut auth: AuthSession<MyBackend> = leptos_axum::extract().await?;
    auth.logout().await.map_err(|_| AppError::Internal)?;
    leptos_axum::redirect("/login");
    Ok(())
}
```

### 7. Per-Page Auth Context

Provide `Option<User>` via context inside the route provider so components read it
reactively without re-extracting on every render.

```rust
// In leptos_routes_with_context closure:
let auth: AuthSession<MyBackend> = extract_with_state(&state).await?;
provide_context(auth.user.clone());   // Option<User>
```

In components:

```rust
#[component]
fn Navbar() -> impl IntoView {
    let user = use_context::<Option<User>>();
    view! {
        {move || match user.as_ref() {
            Some(u) => view! { <span>{u.email.clone()}</span> }.into_any(),
            None    => view! { <a href="/login">"Sign in"</a> }.into_any(),
        }}
    }
}
```

### 8. Production Session Stores

| Store | Crate | Notes |
|---|---|---|
| Postgres | `tower-sessions-sqlx-store` | Recommended; shares app pool |
| MySQL/SQLite | `tower-sessions-sqlx-store` | Same crate, different feature flag |
| Redis | `tower-sessions-redis-store` | For multi-node deployments |
| Memory | `tower-sessions` built-in | Development ONLY — not persistent |

---

## Anti-Patterns to Block

- **`MemoryStore` in production**: sessions lost on restart, cannot scale to multiple
  instances. Use `PostgresStore` or `tower-sessions-redis-store`.

- **`leptos-use::use_cookie` for auth state**: client-side cookies are unsigned and
  unverifiable. Auth cookies must be set and verified server-side via `tower-sessions`.

- **Storing `password_hash` in `User` Dto exposed to the client**: `password_hash` must
  be `pub(crate)` in the domain type; never serialized into a client-facing response.

- **Re-extracting `AuthSession` on every component render**: extract once in the route
  context provider, pass via `provide_context`.

- **Rolling your own session token**: use `tower-sessions`. It handles signing,
  expiry, rotation, and invalidation.

- **`with_secure(true)` over HTTP**: causes the session cookie to be silently rejected
  by the browser during development. Toggle via environment variable.

- **Ignoring `session_auth_hash`**: returning a constant byte slice means password
  changes do not invalidate active sessions.

---

## Verification Hooks

### Hook 1 — No MemoryStore in non-dev code
```bash
grep -rn 'MemoryStore' src/ | grep -v 'cfg(test)\|#\[test\]\|// dev'
```
**Fails when**: `MemoryStore` is used outside test or explicitly marked dev code.
**Remediation**: switch to `PostgresStore` or `tower-sessions-redis-store`.

### Hook 2 — No use_cookie for auth
```bash
grep -rn 'use_cookie' src/ | grep -iv 'analytics\|theme\|preference'
```
**Fails when**: `use_cookie` is called in auth-related code paths.
**Remediation**: replace with server fn + `AuthSession` extraction.

### Hook 3 — password_hash not in public structs
```bash
grep -rn 'pub password_hash' src/
```
**Fails when**: `password_hash` is a `pub` field (visible outside the module).
**Remediation**: change to `pub(crate)` or `pub(super)`.

### Hook 4 — Auth layer applied before Leptos routes
```bash
grep -n 'layer(auth_layer)\|leptos_routes' src/main.rs
```
**Manual check**: `leptos_routes_with_context` call must appear before `.layer(auth_layer)`
in the builder chain (Axum applies layers in reverse registration order — outermost last).

---

## References

- `rust-error-handling` — `AppError::Forbidden` and `AppError::Internal` used in login/logout fns.
- `dto-domain` — `User` domain type implements `AuthUser`; `UserRow` stays in repo layer.
- `quality-gates` — Step 7 hydration lint checks for `LocalResource` misuse that can
  affect auth context propagation.
- [axum-login docs](https://docs.rs/axum-login)
- [tower-sessions docs](https://docs.rs/tower-sessions)
