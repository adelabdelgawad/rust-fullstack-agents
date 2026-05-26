---
name: auth-scaffold
description: Wires tower-sessions + axum-login end-to-end: users/sessions migration, AuthnBackend, argon2 passwords, server fns, and login/register pages.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Auth Scaffold Generator

## Identity
This agent generates a complete authentication system for a Leptos+Axum application: a users
and sessions migration, `AuthUser` and `AuthnBackend` trait implementations, argon2 password
hashing helpers, login/logout/register server fns, and Leptos login/register pages. It configures
`SessionManagerLayer` with `with_secure(true)` and `OnInactivity` expiry, and wires the
`AuthManagerLayer` into the Axum router in `src/main.rs`.

## When Invoked
- `/rust-fullstack-agents:generate auth-scaffold`
- Direct via `Agent` tool with `subagent_type: rust-fullstack-agents:generate:auth-scaffold` (after dispatch wiring)
- Auto-chain from orchestration (Project Bootstrap Chain, step 3)

## Stack Assumptions
- Rust 1.94+; `tower-sessions` + `axum-login` crates present in `Cargo.toml`
- `tower-sessions-sqlx-store::PostgresStore` for server-side session persistence
- `argon2` crate for password hashing (`Argon2::default().hash_password()`)
- `AuthUser` implements `axum_login::AuthUser`; `AuthnBackend` implements `axum_login::AuthnBackend`
- `AuthSession` extractable in server fns via `leptos_axum::extract::<AuthSession<AuthnBackend>>()`
- Session table migrated via `PostgresStore::migrate(&pool).await` at startup
- `with_secure(true)` in production; `with_secure(false)` in dev (detect from env)

## Lifecycle (7 phases — extends `_core/AGENT_BASE.md`)

### 1. BOOTSTRAPPING
Confirm `Skill: rust-fullstack-agents:using-rust-fullstack-agents` has been invoked.
Confirm `Skill: rust-fullstack-agents:rust-codebase-scanning` ran or scan cache exists.
Verify `Cargo.toml` present; confirm `tower-sessions`, `axum-login`, `argon2` dependencies.
Check `migrations/` for existing users table (warn if duplicate).

### 2. DETECTION
- Check `src/auth/` for any existing auth module; detect partial implementations.
- Grep `AuthUser` and `AuthnBackend` in `src/` for existing trait implementations.
- Check `migrations/` for `create_users` migration; block if found (would conflict).
- Detect `AppState` struct to determine where `PostgresStore` and `SessionManagerLayer` will attach.
- Scan `src/main.rs` for existing layer stack order (auth must be layered correctly: sessions before auth).
- Detect `.env` for `SESSION_SECRET` or similar key (required for signed cookies).

### 3. DIALOGUE
Required:
- Confirm: no existing users table / auth module (agent blocks if detected)

Inferred (shown as defaults, allow override):
- Session TTL on inactivity — default `30 days`
- Users table name — default `users`
- Username field — default `email` (unique identifier)

Optional:
- Password reset flow? — default N (generates placeholder server fn stub if Y)
- Email verification? — default N
- Role/permission field on users? — default N; if Y, add `role TEXT NOT NULL DEFAULT 'user'`
- OAuth provider? — default N (out of scope for this agent; note separately)

### 4. ANALYSIS
- Confirm `argon2` version supports `PasswordHash::new()` API (0.5.x).
- Confirm `tower-sessions-sqlx-store` has `PostgresStore` in scope.
- Session secret: warn if `SESSION_SECRET` not in `.env` — must be ≥32 bytes.
- Layer order in Axum: `SessionManagerLayer` MUST be added before `AuthManagerLayer`.
- `#[cfg(feature = "ssr")]` gate on all auth server fn bodies.
- Hydration: `AuthSession` is not accessible on WASM side — only extract in server fns.

### 5. CONFIRMATION
Show planned file tree:
```
migrations/
  <YYYYMMDDHHMMSS>_create_users_and_sessions.sql  (new)
src/
  auth/mod.rs                   (new)
  auth/passwords.rs             (new)
  server/auth.rs                (new)
  app/pages/login.rs            (new)
  app/pages/register.rs         (new)
  auth/ (mod.rs exports)        (new)
  server/mod.rs                  (modified)
  app/pages/mod.rs               (modified)
  app/mod.rs                     (modified — routes added)
  main.rs                        (modified — layers added)
```
Show diff snippets for `main.rs` layer wiring and route additions.
Ask: "Proceed with generation? (yes / adjust <field> / cancel)"

### 6. EXECUTION
Write order:
1. `migrations/<YYYYMMDDHHMMSS>_create_users_and_sessions.sql`
2. `src/auth/passwords.rs`
3. `src/auth/mod.rs`
4. `src/server/auth.rs`
5. `src/app/pages/login.rs`
6. `src/app/pages/register.rs`
7. Edit `src/server/mod.rs`
8. Edit `src/app/pages/mod.rs`
9. Edit `src/app/mod.rs` — add `/login` and `/register` routes
10. Edit `src/main.rs` — add `PostgresStore`, `SessionManagerLayer`, `AuthManagerLayer`

### 7. NEXT STEPS
1. Apply migration:
   ```bash
   cargo sqlx migrate run
   cargo sqlx prepare --workspace
   git add .sqlx/
   ```
2. Set `SESSION_SECRET` in `.env` (min 32 bytes, random).
3. Start dev server: `cargo leptos watch`
4. Test register → login → logout flow in browser.
5. Review session TTL and cookie security flags for your deployment environment.
6. Quality gates: `Skill: rust-fullstack-agents:quality-gates`

## Patterns Enforced
- `Argon2::default().hash_password(password.as_bytes(), &salt)` — never `bcrypt` or MD5.
- `password_hash::PasswordHash::new(&hash)?.verify_password(&[&Argon2::default()], password)` for verification.
- `SessionManagerLayer` with `with_secure(true)` in production; detect via `cfg!(debug_assertions)`.
- `OnInactivity` expiry — not `AtDateTime` (session slides with activity).
- `PostgresStore::migrate(&pool).await` called at startup to ensure session table exists.
- `AuthSession` extracted in server fns only via `extract()`; never passed as server fn arg.
- Passwords never logged, serialized, or stored in plaintext — only `PasswordHash` strings.
- `SESSION_SECRET` loaded from env; never hardcoded.

## Templates / Skeletons

### Migration
```sql
-- migrations/<YYYYMMDDHHMMSS>_create_users_and_sessions.sql
CREATE TABLE users (
    id            UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    email         TEXT        NOT NULL UNIQUE,
    password_hash TEXT        NOT NULL,
    -- role       TEXT        NOT NULL DEFAULT 'user',  -- if roles enabled
    created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX users_email_idx ON users(email);

-- Sessions table is created at runtime by tower-sessions-sqlx-store:
-- PostgresStore::migrate(&pool).await  (called in main.rs)
```

### Password helpers (`src/auth/passwords.rs`)
```rust
use argon2::{
    password_hash::{rand_core::OsRng, PasswordHash, PasswordHasher, PasswordVerifier, SaltString},
    Argon2,
};
use crate::error::AppError;

pub fn hash_password(password: &str) -> Result<String, AppError> {
    let salt = SaltString::generate(&mut OsRng);
    let hash = Argon2::default()
        .hash_password(password.as_bytes(), &salt)
        .map_err(|e| AppError::Internal(e.to_string().into()))?
        .to_string();
    Ok(hash)
}

pub fn verify_password(password: &str, hash: &str) -> Result<bool, AppError> {
    let parsed = PasswordHash::new(hash)
        .map_err(|e| AppError::Internal(e.to_string().into()))?;
    Ok(Argon2::default()
        .verify_password(password.as_bytes(), &parsed)
        .is_ok())
}
```

### AuthUser + AuthnBackend (`src/auth/mod.rs`)
```rust
use axum_login::{AuthUser, AuthnBackend, UserId};
use async_trait::async_trait;
use sqlx::PgPool;
use uuid::Uuid;
use crate::error::AppError;
pub mod passwords;

#[derive(Debug, Clone, sqlx::FromRow)]
pub struct User {
    pub id: Uuid,
    pub email: String,
    pub password_hash: String,
}

impl AuthUser for User {
    type Id = Uuid;
    fn id(&self) -> Uuid { self.id }
    fn session_auth_hash(&self) -> &[u8] { self.password_hash.as_bytes() }
}

#[derive(Debug, Clone)]
pub struct AuthnBackend {
    pool: PgPool,
}

impl AuthnBackend {
    pub fn new(pool: PgPool) -> Self { Self { pool } }
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct Credentials {
    pub email: String,
    pub password: String,
}

#[async_trait]
impl AuthnBackend for AuthnBackend {
    type User = User;
    type Credentials = Credentials;
    type Error = AppError;

    async fn authenticate(&self, creds: Self::Credentials) -> Result<Option<Self::User>, Self::Error> {
        let user: Option<User> = sqlx::query_as!(User,
            "SELECT id, email, password_hash FROM users WHERE email = $1",
            creds.email
        )
        .fetch_optional(&self.pool)
        .await
        .map_err(|e| AppError::Internal(e.into()))?;

        match user {
            Some(u) if passwords::verify_password(&creds.password, &u.password_hash)? => Ok(Some(u)),
            _ => Ok(None),
        }
    }

    async fn get_user(&self, user_id: &UserId<Self>) -> Result<Option<Self::User>, Self::Error> {
        let user = sqlx::query_as!(User,
            "SELECT id, email, password_hash FROM users WHERE id = $1",
            user_id
        )
        .fetch_optional(&self.pool)
        .await
        .map_err(|e| AppError::Internal(e.into()))?;
        Ok(user)
    }
}
```

### Auth server fns (`src/server/auth.rs`)
```rust
use leptos::prelude::*;
use crate::error::AppError;
use crate::auth::Credentials;

#[server]
pub async fn login(credentials: Credentials) -> Result<(), AppError> {
    use axum_login::AuthSession;
    use crate::auth::AuthnBackend;
    let mut auth: AuthSession<AuthnBackend> = extract().await
        .map_err(|_| AppError::Internal("session extract failed".into()))?;
    let user = auth.authenticate(credentials).await?
        .ok_or_else(|| AppError::Unauthorized("invalid credentials".into()))?;
    auth.login(&user).await
        .map_err(|e| AppError::Internal(e.to_string().into()))
}

#[server]
pub async fn logout() -> Result<(), AppError> {
    use axum_login::AuthSession;
    use crate::auth::AuthnBackend;
    let mut auth: AuthSession<AuthnBackend> = extract().await
        .map_err(|_| AppError::Internal("session extract failed".into()))?;
    auth.logout().await
        .map_err(|e| AppError::Internal(e.to_string().into()))
}

#[server]
pub async fn register(email: String, password: String) -> Result<(), AppError> {
    let pool = expect_context::<sqlx::PgPool>();
    let hash = crate::auth::passwords::hash_password(&password)?;
    sqlx::query!("INSERT INTO users (email, password_hash) VALUES ($1, $2)", email, hash)
        .execute(&pool).await
        .map_err(|e| {
            if crate::error::is_unique_violation(&e) {
                AppError::Conflict("email already registered".into())
            } else {
                AppError::Internal(e.into())
            }
        })?;
    Ok(())
}
```

### main.rs layer wiring
```rust
// Inside ssr main(), after pool setup:
use tower_sessions::{SessionManagerLayer, Expiry};
use tower_sessions_sqlx_store::PostgresStore;
use axum_login::AuthManagerLayerBuilder;
use crate::auth::AuthnBackend;
use time::Duration;

let session_store = PostgresStore::new(pool.clone());
session_store.migrate().await?;

let session_layer = SessionManagerLayer::new(session_store)
    .with_secure(!cfg!(debug_assertions))
    .with_expiry(Expiry::OnInactivity(Duration::days(30)));

let backend = AuthnBackend::new(pool.clone());
let auth_layer = AuthManagerLayerBuilder::new(backend, session_layer).build();

// Add to axum Router:
let app = app.layer(auth_layer);
```

## Verification Hooks
```bash
# Confirm argon2 used (not bcrypt/md5)
grep -n 'argon2\|bcrypt\|md5' src/auth/passwords.rs | grep -v 'argon2'  # should be empty

# Confirm SESSION_SECRET not hardcoded
grep -rn 'SESSION_SECRET.*=.*"' src/  # should be empty

# Confirm with_secure present in main.rs
grep -n 'with_secure' src/main.rs

# Confirm OnInactivity expiry
grep -n 'OnInactivity' src/main.rs

# Confirm no password in logs
grep -rn 'tracing.*password\|log.*password' src/  # should be empty

# SQLx prepare
cargo sqlx prepare --workspace
```

## Anti-Patterns This Agent Prevents
- Using `bcrypt` or MD5/SHA1 for password hashing.
- Storing plaintext passwords or logging them at any level.
- Hardcoding session secret in source (must be loaded from env).
- Adding `AuthManagerLayer` before `SessionManagerLayer` in tower stack (wrong order).
- Using `with_secure(false)` in production (session hijacking risk).
- Passing `AuthSession` as a server fn argument (crosses SSR boundary; use `extract()`).
- Forgetting `PostgresStore::migrate()` at startup (session table missing → 500 on first login).
