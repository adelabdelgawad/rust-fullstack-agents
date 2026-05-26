---
name: sqlx-errors
description: Map sqlx::Error variants to typed AppError responses using cross-database-safe DatabaseError trait methods, never leaking raw error strings or hardcoded Postgres error codes to clients. Auto-triggers when writing error handling for database operations or implementing From<sqlx::Error> for an application error type.
---

# SQLx Errors

## When to Use

Invoke before:
- Implementing `From<sqlx::Error>` or `impl IntoResponse for AppError`.
- Handling unique constraint violations, foreign key violations, or check violations.
- Deciding which `sqlx::Error` variants map to which HTTP status codes.
- Logging database errors without leaking details to API clients.

## Core Patterns

### Pattern 1 — AppError Mapping Rules

| `sqlx::Error` variant / condition | Maps to | HTTP Status |
|---|---|---|
| `RowNotFound` | `AppError::NotFound` | 404 |
| `DatabaseError` → unique violation | `AppError::Conflict(constraint)` | 409 |
| `DatabaseError` → check violation | `AppError::Validation(message)` | 422 |
| `DatabaseError` → FK violation | `AppError::Conflict(constraint)` | 409 |
| Any other `sqlx::Error` | log + `AppError::Internal` | 500 |

```rust
use sqlx::Error as SqlxError;

impl From<SqlxError> for AppError {
    fn from(err: SqlxError) -> Self {
        match err {
            SqlxError::RowNotFound => AppError::NotFound,

            SqlxError::Database(db_err) => {
                if db_err.is_unique_violation() {
                    let constraint = db_err
                        .constraint()
                        .unwrap_or("unknown_constraint")
                        .to_string();
                    AppError::Conflict(constraint)
                } else if db_err.is_check_violation() {
                    let msg = db_err.message().to_string();
                    AppError::Validation(msg)
                } else if db_err.is_foreign_key_violation() {
                    let constraint = db_err
                        .constraint()
                        .unwrap_or("unknown_fk")
                        .to_string();
                    AppError::Conflict(format!("foreign key: {constraint}"))
                } else {
                    tracing::error!("database error: {db_err}");
                    AppError::Internal
                }
            }

            SqlxError::PoolTimedOut => {
                tracing::error!("db pool timed out");
                AppError::Internal
            }

            other => {
                tracing::error!("sqlx error: {other}");
                AppError::Internal
            }
        }
    }
}
```

### Pattern 2 — Cross-Database-Safe Violation Checks

Use `DatabaseError` trait methods — never hardcode Postgres error codes.

```rust
use sqlx::error::DatabaseError;

// GOOD: cross-DB-safe
if db_err.is_unique_violation() { /* ... */ }
if db_err.is_foreign_key_violation() { /* ... */ }
if db_err.is_check_violation() { /* ... */ }

// GOOD: using ErrorKind for exhaustive matching
use sqlx::error::ErrorKind;
match db_err.kind() {
    ErrorKind::UniqueViolation     => { /* ... */ }
    ErrorKind::ForeignKeyViolation => { /* ... */ }
    ErrorKind::CheckViolation      => { /* ... */ }
    ErrorKind::NotNullViolation    => { /* ... */ }
    ErrorKind::Other               => { /* ... */ }
}

// BAD: Postgres-specific code hardcoded — breaks on MySQL/SQLite, fragile
if db_err.code().map(|c| c == "23505").unwrap_or(false) { /* ... */ }  // ← never do this
if db_err.message().contains("23503") { /* ... */ }                    // ← never do this
```

### Pattern 3 — Access Pattern for DatabaseError

`sqlx::Error::Database` contains a boxed `dyn DatabaseError`. Access via `as_database_error()`:

```rust
fn classify_db_error(err: &sqlx::Error) -> Option<AppError> {
    err.as_database_error().map(|db_err| {
        if db_err.is_unique_violation() {
            AppError::Conflict(db_err.constraint().unwrap_or("").to_string())
        } else if db_err.is_check_violation() {
            AppError::Validation(db_err.message().to_string())
        } else {
            tracing::error!("unclassified db error: {} (code: {:?})", db_err.message(), db_err.code());
            AppError::Internal
        }
    })
}
```

### Pattern 4 — Full AppError Type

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
    fn into_response(self) -> axum::response::Response {
        use axum::http::StatusCode;
        use axum::Json;

        let (status, client_msg) = match &self {
            AppError::NotFound       => (StatusCode::NOT_FOUND, "not found".to_string()),
            AppError::Conflict(c)   => (StatusCode::CONFLICT, format!("conflict: {c}")),
            AppError::Validation(m) => (StatusCode::UNPROCESSABLE_ENTITY, m.clone()),
            AppError::Unauthorized  => (StatusCode::UNAUTHORIZED, "unauthorized".to_string()),
            AppError::Internal      => {
                // Log the full error server-side; send generic message to client
                tracing::error!("internal error: {:?}", self);
                (StatusCode::INTERNAL_SERVER_ERROR, "internal server error".to_string())
            }
        };

        (status, Json(serde_json::json!({ "error": client_msg }))).into_response()
    }
}

// sqlx::Error conversion wires into ? operator automatically
impl From<sqlx::Error> for AppError {
    fn from(err: sqlx::Error) -> Self {
        // ... (see Pattern 1)
    }
}
```

### Pattern 5 — Handling RowNotFound in fetch_optional Context

When using `fetch_optional`, `RowNotFound` is never returned (the variant applies only to
`fetch_one`). Handle `None` explicitly:

```rust
pub async fn get_user(pool: &PgPool, id: Uuid) -> Result<User, AppError> {
    sqlx::query_as!(User, "SELECT * FROM users WHERE id = $1", id)
        .fetch_optional(pool)
        .await?           // ? converts sqlx::Error to AppError via From impl
        .ok_or(AppError::NotFound)  // None → NotFound
}

// Avoid fetch_one for user-facing lookups (returns RowNotFound error, less graceful):
pub async fn get_user_bad(pool: &PgPool, id: Uuid) -> Result<User, AppError> {
    sqlx::query_as!(User, "SELECT * FROM users WHERE id = $1", id)
        .fetch_one(pool)  // ← RowNotFound if not found — mapped by From impl, but less explicit
        .await
        .map_err(AppError::from)
}
```

### Pattern 6 — sqlx::Error Variant Reference

Full variant list for exhaustive error handling:

```rust
// Match what matters; fallthrough everything else to Internal + log
match err {
    SqlxError::RowNotFound          => AppError::NotFound,
    SqlxError::Database(db_err)     => { /* Pattern 1 */ }
    SqlxError::PoolTimedOut         => { tracing::error!(...); AppError::Internal }
    SqlxError::PoolClosed           => { tracing::error!(...); AppError::Internal }
    SqlxError::Configuration(e)     => { tracing::error!("config: {e}"); AppError::Internal }
    SqlxError::Io(e)                => { tracing::error!("io: {e}"); AppError::Internal }
    SqlxError::Tls(e)               => { tracing::error!("tls: {e}"); AppError::Internal }
    SqlxError::ColumnDecode { .. }  => { tracing::error!("decode: {err}"); AppError::Internal }
    SqlxError::Migrate(e)           => { tracing::error!("migrate: {e}"); AppError::Internal }
    _                               => { tracing::error!("sqlx: {err}"); AppError::Internal }
}
```

## Anti-Patterns to Block

- Hardcoded Postgres error codes (`"23505"`, `"23503"`, `"23514"`) → use
  `is_unique_violation()` / `is_foreign_key_violation()` / `is_check_violation()` instead.
- Leaking `sqlx::Error::to_string()` to the HTTP response body → always log server-side,
  return a generic client message.
- Leaking `db_err.message()` for `DatabaseError` → safe to log, but never expose
  Postgres internal error messages to clients (may reveal schema details).
- Using `unwrap()` or `expect()` on `sqlx::Result` in handler code → convert with `?` and
  the `From<sqlx::Error>` impl.
- Missing `AppError::Internal` arm for unclassified `DatabaseError` subtypes → always
  have a fallthrough that logs and returns 500.
- `fetch_one` for user-facing lookups without mapping `RowNotFound` → use `fetch_optional`
  and map `None` to `AppError::NotFound`.

## Verification Hooks

```bash
# Detect hardcoded Postgres error codes (cross-DB unsafe)
grep -rn '"23505"\|"23503"\|"23514"\|"23502"\|"23000"' src/

# Detect sqlx error to_string() leaked to response (common leak vector)
grep -rn 'sqlx.*to_string()\|err\.to_string()' src/ | grep 'Json\|body\|response\|into_response'

# Detect unwrap/expect on sqlx results in handler code
grep -rn '\.unwrap()\|\.expect(' src/ | grep -v '#\[cfg(test)\]\|test\|//'

# Detect raw String error returns (missing typed AppError)
grep -rn 'Err(String::\|Err("' src/ | grep 'async fn\|handler\|server'

# Confirm From<sqlx::Error> for AppError exists
grep -rn 'From<sqlx::Error>' src/ || echo "WARN: From<sqlx::Error> for AppError not found"

# Detect fetch_one in user-facing lookup functions (should be fetch_optional)
grep -rn '\.fetch_one(' src/ | grep -v '#\[cfg(test)\]\|test\|migrate'
```

## References

- https://docs.rs/sqlx/latest/sqlx/error/enum.Error.html
- https://docs.rs/sqlx/latest/sqlx/error/trait.DatabaseError.html
- https://docs.rs/sqlx/latest/sqlx/error/enum.ErrorKind.html
- https://github.com/tokio-rs/axum/tree/main/examples/error-handling
