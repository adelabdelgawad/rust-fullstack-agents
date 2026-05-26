---
name: module-auth
description: Installs the complete auth scaffold — tower-sessions, axum-login, DB-backed user store, and login/logout server fns — into an existing project.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# module-auth — Auth Scaffold Installation

## Identity

Adds a full auth layer to an existing Leptos+Axum project: Postgres `users` table migration,
`User` entity and `AuthUser` trait implementation, `axum-login` backend, `tower-sessions`
session layer wiring in `main.rs`, and login/logout server functions. Argon2 password hashing
is used by default (via the `argon2` crate). Passkey / OAuth flows are out of scope.

Can be chained automatically from `project-leptos-axum` (if auth=Y in scaffold dialogue) or
invoked standalone to add auth to an existing project.

---

## When Invoked

- User runs `project-leptos-axum` or `project-leptos-workspace` with auth=Y.
- User says "add authentication" or "add login/logout to the project".
- Invoked standalone: `/rust-fullstack-agents:scaffold module-auth`.

---

## Stack Assumptions

| Dependency                 | Version   | Features                                          |
|----------------------------|-----------|---------------------------------------------------|
| tower-sessions             | 0.14.x    | (no extra features required on the core crate)    |
| tower-sessions-sqlx-store  | 0.14.x    | features: postgres                                |
| axum-login                 | 0.17.x    |                                                   |
| async-trait                | 0.1.x     | (required by axum-login's AuthnBackend)           |
| argon2                     | 0.5.x     | features: std                                     |
| password-hash              | 0.5.x     | features: rand_core                               |

These are added to `Cargo.toml` under `ssr` feature gate only.

SQLx features required: `postgres`, `uuid`, `chrono`, `macros`. All assumed present from
project scaffold.

---

## Lifecycle

### Phase 1 — BOOTSTRAPPING

1. Confirm `using-rust-fullstack-agents` invoked.
2. Confirm `rust-codebase-scanning` ran.
3. Confirm project is a valid Leptos+Axum project:
   ```bash
   grep -q 'leptos_axum' Cargo.toml || \
     grep -rq 'leptos_axum' */Cargo.toml 2>/dev/null || \
     echo "ERROR: leptos_axum not found — run project scaffold first"
   ```
4. Check for existing auth:
   ```bash
   grep -rn 'AuthSession\|axum_login\|tower_sessions' src/ && \
     echo "WARNING: auth already present — re-running will overwrite auth files"
   ```

### Phase 2 — DETECTION

```bash
# Locate main.rs (single-crate or workspace server crate)
find . -name 'main.rs' -path '*/src/main.rs' | grep -v target

# Detect existing users table
grep -rn 'CREATE TABLE.*users\|users.*CREATE TABLE' migrations/

# Detect AppError
grep -rn 'enum AppError' src/

# Detect tower-sessions / axum-login already in Cargo.toml
grep -E 'tower-sessions|axum-login|argon2' Cargo.toml || \
  grep -rE 'tower-sessions|axum-login|argon2' */Cargo.toml 2>/dev/null
```

### Phase 3 — DIALOGUE

```
Installing auth scaffold.

  Users table name (default: users):
  > [OPTIONAL, default: users]

  Include email_verified column?
  > [y/N]  [OPTIONAL, default: N]

  Session store backend:
  > postgres  — tower-sessions-sqlx-store (recommended; reuses existing pool)
  > memory    — in-process only; not suitable for production
  > [OPTIONAL, default: postgres]

  Session TTL (seconds):
  > [OPTIONAL, default: 86400 (24 hours)]

  Cookie name:
  > [OPTIONAL, default: "session"]

  Enforce HTTPS-only cookies (with_secure)?
  > [Y/n]  [OPTIONAL, default: Y — set to N only for local HTTP dev]
```

### Phase 4 — ANALYSIS

1. Confirm `sqlx` features include `postgres`, `uuid`, `chrono`, `macros`.
2. Check for migration timestamp collision:
   ```bash
   date -u +%Y%m%d%H%M%S
   ls migrations/ | grep -E '^[0-9]+_create_users'
   ```
3. Verify `src/auth/` does not already exist (or confirm overwrite).
4. Confirm `AppError` has a `Forbidden` variant for auth failures.

### Phase 5 — CONFIRMATION

```
New files:
  migrations/20260525XXXXXX_create_users.sql
  src/auth/mod.rs            (re-exports)
  src/auth/model.rs          (User struct, AuthUser impl)
  src/auth/backend.rs        (AuthnBackend impl for Postgres)
  src/auth/server_fns.rs     (login, logout, get_current_user server fns)

Modified files:
  Cargo.toml
  +  tower-sessions             = { version = "0.14", optional = true }
  +  tower-sessions-sqlx-store  = { version = "0.14", features = ["postgres"], optional = true }
  +  axum-login                 = { version = "0.17", optional = true }
  +  async-trait                = { version = "0.1",  optional = true }
  +  argon2                     = { version = "0.5",  features = ["std"], optional = true }
  +  password-hash              = { version = "0.5",  features = ["rand_core"], optional = true }
  (added under [features] ssr = [...])

  src/lib.rs or app/src/lib.rs
  +  pub mod auth;

  src/main.rs or server/src/main.rs
  +  SessionLayer and AuthManagerLayerBuilder wiring

After generation, run:
  cargo sqlx prepare --workspace
  git add .sqlx/
```

Ask: "Proceed? (yes / adjust <field> / cancel)"

### Phase 6 — EXECUTION

**Step 1 — Migration**

```sql
-- migrations/20260525XXXXXX_create_users.sql
CREATE TABLE users (
    id              UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    email           TEXT        NOT NULL UNIQUE,
    password_hash   TEXT        NOT NULL,
    display_name    TEXT        NOT NULL DEFAULT '',
    email_verified  BOOLEAN     NOT NULL DEFAULT FALSE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_users_email ON users (email);
```

**Step 2 — `src/auth/model.rs`**

```rust
use axum_login::AuthUser;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Debug, Clone, sqlx::FromRow)]
pub struct User {
    pub id:             Uuid,
    pub email:          String,
    pub password_hash:  String,
    pub display_name:   String,
    pub email_verified: bool,
}

/// Wire-safe DTO — safe to include in server fn returns.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UserDto {
    pub id:           Uuid,
    pub email:        String,
    pub display_name: String,
}

impl AuthUser for User {
    type Id = Uuid;
    fn id(&self) -> Self::Id { self.id }
    fn session_auth_hash(&self) -> &[u8] { self.password_hash.as_bytes() }
}

impl From<User> for UserDto {
    fn from(u: User) -> Self {
        Self { id: u.id, email: u.email, display_name: u.display_name }
    }
}
```

**Step 3 — `src/auth/backend.rs`**

```rust
use argon2::{Argon2, PasswordHash, PasswordVerifier};
use async_trait::async_trait;
use axum_login::{AuthnBackend, UserId};
use sqlx::PgPool;

use super::model::User;
use crate::error::AppError;

#[derive(Debug, Clone)]
pub struct AuthBackend {
    pool: PgPool,
}

impl AuthBackend {
    pub fn new(pool: PgPool) -> Self { Self { pool } }
}

#[derive(Debug, Clone, serde::Deserialize)]
pub struct Credentials {
    pub email:    String,
    pub password: String,
}

#[async_trait]
impl AuthnBackend for AuthBackend {
    type User  = User;
    type Credentials = Credentials;
    type Error = AppError;

    async fn authenticate(
        &self,
        creds: Self::Credentials,
    ) -> Result<Option<Self::User>, Self::Error> {
        let user = sqlx::query_as!(
            User,
            r#"SELECT * FROM users WHERE email = $1"#,
            creds.email,
        )
        .fetch_optional(&self.pool)
        .await?;

        let Some(user) = user else { return Ok(None) };

        let parsed = PasswordHash::new(&user.password_hash)
            .map_err(|_| AppError::Internal)?;
        let ok = Argon2::default()
            .verify_password(creds.password.as_bytes(), &parsed)
            .is_ok();

        Ok(if ok { Some(user) } else { None })
    }

    async fn get_user(&self, user_id: &UserId<Self>) -> Result<Option<Self::User>, Self::Error> {
        let user = sqlx::query_as!(
            User,
            r#"SELECT * FROM users WHERE id = $1"#,
            user_id,
        )
        .fetch_optional(&self.pool)
        .await?;
        Ok(user)
    }
}
```

**Step 4 — `src/auth/server_fns.rs`**

```rust
use leptos::prelude::*;
use crate::error::AppError;
use super::model::UserDto;

#[server(Login, "/api")]
pub async fn login(email: String, password: String) -> Result<UserDto, AppError> {
    use axum_login::AuthSession;
    use leptos_axum::extract;
    use super::backend::{AuthBackend, Credentials};

    let mut auth: axum_login::AuthSession<AuthBackend> = extract().await
        .map_err(|_| AppError::Internal)?;

    let user = auth.authenticate(Credentials { email, password }).await
        .map_err(|_| AppError::Forbidden)?
        .ok_or(AppError::Forbidden)?;

    auth.login(&user).await.map_err(|_| AppError::Internal)?;
    Ok(user.into())
}

#[server(Logout, "/api")]
pub async fn logout() -> Result<(), AppError> {
    use axum_login::AuthSession;
    use leptos_axum::extract;
    use super::backend::AuthBackend;

    let mut auth: axum_login::AuthSession<AuthBackend> = extract().await
        .map_err(|_| AppError::Internal)?;
    auth.logout().await.map_err(|_| AppError::Internal)?;
    Ok(())
}

#[server(GetCurrentUser, "/api")]
pub async fn get_current_user() -> Result<Option<UserDto>, AppError> {
    use axum_login::AuthSession;
    use leptos_axum::extract;
    use super::backend::AuthBackend;

    let auth: axum_login::AuthSession<AuthBackend> = extract().await
        .map_err(|_| AppError::Internal)?;
    Ok(auth.user.map(Into::into))
}
```

**Step 5 — `src/auth/mod.rs`**

```rust
pub mod backend;
pub mod model;
pub mod server_fns;
pub use backend::AuthBackend;
pub use model::{User, UserDto};
pub use server_fns::{get_current_user, login, logout};
```

**Step 6** — Inject into `main.rs`:

```rust
// Add after pool setup, before Router construction:
use tower_sessions::{Expiry, SessionManagerLayer};
use tower_sessions_sqlx_store::PostgresStore;
use axum_login::AuthManagerLayerBuilder;
use crate::auth::AuthBackend;

let session_store = PostgresStore::new(pool.clone());
session_store.migrate().await.expect("session store migration failed");

let session_layer = SessionManagerLayer::new(session_store)
    .with_secure(true)                          // set false for local HTTP dev
    .with_same_site(tower_sessions::cookie::SameSite::Lax)
    .with_expiry(Expiry::OnInactivity(
        tower_sessions::cookie::time::Duration::seconds(86400),
    ));

let auth_backend = AuthBackend::new(pool.clone());
let auth_layer   = AuthManagerLayerBuilder::new(auth_backend, session_layer).build();

// Apply layers to router (after all routes, before serve):
let app = app.layer(auth_layer);
```

**Step 7** — Update `Cargo.toml` ssr features (Edit tool).
**Step 8** — Add `pub mod auth;` to `src/lib.rs` (Edit tool).

### Phase 7 — NEXT STEPS

```
1. Run migrations:
     cargo sqlx migrate run

2. Prepare offline cache:
     cargo sqlx prepare --workspace
     git add .sqlx/

3. Create a user (seed script or psql):
     INSERT INTO users (email, password_hash, display_name)
     VALUES ('admin@example.com', '<argon2-hash>', 'Admin');

4. Review session TTL and cookie security flags in main.rs.

5. Run quality gates:
     Invoke: Skill: rust-fullstack-agents:quality-gates
```

---

## Patterns Enforced

- Password stored as Argon2 hash — never plaintext.
- `User` struct (sqlx::FromRow) not exposed in server fn return types — `UserDto` used.
- Auth server fns extract `AuthSession` via `leptos_axum::extract()` — no global state.
- `with_secure(true)` on `SessionManagerLayer` by default; only disabled with explicit comment.
- `SameSite::Lax` minimum on session cookie.
- `session_store.migrate()` called at startup — creates `tower_sessions` table automatically.

---

## Templates / Skeletons

Full migration SQL in Phase 6 Step 1.
Full `backend.rs` with `AuthnBackend` impl in Phase 6 Step 3.
Full server fn set in Phase 6 Step 4.
Full `main.rs` injection snippet in Phase 6 Step 6.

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

| Anti-pattern                                     | Prevention                                       |
|--------------------------------------------------|--------------------------------------------------|
| Plaintext password in DB                         | Argon2 hash enforced; no `md5` or `sha256`       |
| `User` in server fn return type                  | `UserDto` conversion always included             |
| Hardcoded JWT secret or session key              | No JWT generated; tower-sessions uses DB store   |
| Missing `with_secure(true)`                      | Default is `true`; override is commented         |
| `Extension<AuthSession>` instead of `extract()` | `leptos_axum::extract()` pattern only            |
| Auth fn without `#[cfg(feature = "ssr")]`        | All backend code gated via ssr feature           |
| `unwrap()` in auth fn bodies                     | `map_err` + `?` throughout                       |
