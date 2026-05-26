---
name: dto-domain
description: Separate Row, Dto, and Domain types in Leptos+SQLx projects; enforce newtype wrappers, conversion direction, and validation placement. Trigger keywords: DTO, domain, Row, struct, serialize, deserialize, newtype, UserId, validation, FromRow, wire type.
---

# DTO / Domain Separation

## When to Use

- When generating any new database-backed entity (user, product, order, etc.).
- When a `FromRow` struct is being exposed directly as a server fn return type.
- When a raw `String` or `Uuid` is used as a field type where a domain newtype belongs.
- When adding validation logic to a struct that is also a wire type.
- NOT for read-only projection structs returned only within the same module — those can
  stay informal until they cross a module boundary.

---

## Core Patterns

### 1. Three-Layer Architecture

Every entity has exactly three struct shapes. Keep them in separate submodules or files
to prevent accidental mixing.

```
src/
  users/
    mod.rs          ← re-exports Dto + Domain only
    row.rs          ← Row (SQLx only, private outside module)
    dto.rs          ← Dto (wire shape, serde)
    domain.rs       ← Domain value objects + newtypes
    repo.rs         ← Row ↔ Dto conversions live here
```

**Row** — SQLx `FromRow`, internal only:
```rust
// users/row.rs  (pub(crate) or pub(super))
#[derive(sqlx::FromRow)]
pub(crate) struct UserRow {
    pub id: uuid::Uuid,
    pub email: String,
    pub password_hash: String,   // never in Dto
    pub created_at: chrono::DateTime<chrono::Utc>,
}
```

**Dto** — wire shape, `Serialize + Deserialize + Clone`:
```rust
// users/dto.rs
use serde::{Deserialize, Serialize};
use crate::users::domain::UserId;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UserDto {
    pub id: UserId,
    pub email: String,
    pub created_at: chrono::DateTime<chrono::Utc>,
}

// Conversion from Row (in repo.rs, not in dto.rs itself):
// impl From<UserRow> for UserDto { ... }
```

**Domain** — invariant-carrying value objects:
```rust
// users/domain.rs
use serde::{Deserialize, Serialize};

#[derive(Copy, Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize, sqlx::Type)]
#[sqlx(transparent)]
pub struct UserId(pub uuid::Uuid);

#[derive(Clone, Debug)]
pub struct EmailAddress(String);

impl TryFrom<String> for EmailAddress {
    type Error = crate::error::AppError;
    fn try_from(raw: String) -> Result<Self, Self::Error> {
        if raw.contains('@') && raw.len() > 3 {
            Ok(EmailAddress(raw))
        } else {
            Err(crate::error::AppError::Validation(
                format!("invalid email: {raw}")
            ))
        }
    }
}

impl EmailAddress {
    pub fn as_str(&self) -> &str { &self.0 }
}
```

### 2. Conversion Direction

Conversions always flow in one direction:

```
Row  →(From<Row> for Dto)→  Dto  →(TryFrom<Dto> for Domain)→  Domain
```

Never reverse: do not implement `From<Domain>` for `Row` for reading. For writes
(INSERT/UPDATE), convert `Dto` → SQL params inline in the repo function, not via
a `Row` constructor.

```rust
// users/repo.rs
use super::{dto::UserDto, row::UserRow};

impl From<UserRow> for UserDto {
    fn from(r: UserRow) -> Self {
        UserDto {
            id: UserId(r.id),
            email: r.email,
            created_at: r.created_at,
        }
    }
}

pub async fn find_by_id(
    pool: &sqlx::PgPool,
    id: UserId,
) -> Result<Option<UserDto>, crate::error::AppError> {
    let row = sqlx::query_as!(UserRow,
        "SELECT id, email, password_hash, created_at FROM users WHERE id = $1",
        id.0
    )
    .fetch_optional(pool)
    .await?;           // sqlx::Error → AppError::Db via #[from]
    Ok(row.map(UserDto::from))
}
```

### 3. Newtype Pattern for Scalars

Every domain ID and constrained scalar gets a newtype. Bare `Uuid`/`i64` in function
signatures hide which domain concept is meant.

```rust
// Minimum derive set for a DB-mapped ID newtype:
#[derive(Copy, Clone, Debug, PartialEq, Eq, Hash,
         Serialize, Deserialize, sqlx::Type)]
#[sqlx(transparent)]
pub struct OrderId(pub uuid::Uuid);

#[derive(Copy, Clone, Debug, PartialEq, Eq, Hash,
         Serialize, Deserialize, sqlx::Type)]
#[sqlx(transparent)]
pub struct UserId(pub uuid::Uuid);
```

`#[sqlx(transparent)]` forwards encode/decode to the inner type without a custom codec.

### 4. Validation with `validator` Crate

Use `#[derive(Validate)]` on Dto types for server fn input validation. Validate at the
server fn boundary before touching the DB.

```rust
use validator::Validate;

#[derive(Debug, Clone, Serialize, Deserialize, Validate)]
pub struct CreateUserDto {
    #[validate(email)]
    pub email: String,

    #[validate(length(min = 8, max = 72))]
    pub password: String,

    #[validate(length(min = 1, max = 100))]
    pub display_name: String,
}
```

Server fn usage:

```rust
#[server]
pub async fn create_user(input: CreateUserDto) -> Result<UserDto, AppError> {
    input.validate().map_err(|e| AppError::Validation(e.to_string()))?;
    // ... proceed to repo
}
```

### 5. `serde` Naming Convention

Default: `snake_case` (Rust default). Apply `#[serde(rename_all = "camelCase")]` ONLY
when a JavaScript client (not Leptos server fns) consumes the JSON directly.

```rust
// Pure Leptos — no rename needed:
#[derive(Serialize, Deserialize)]
pub struct ProductDto {
    pub product_name: String,    // serializes as "product_name"
    pub unit_price: f64,
}

// REST API consumed by JS:
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProductApiDto {
    pub product_name: String,    // serializes as "productName"
    pub unit_price: f64,
}
```

### 6. Password / Sensitive Fields

Sensitive fields (`password_hash`, `secret_token`) live **only** in `Row`. They must
never appear in `Dto`. Use a marker type if you need to pass hashed passwords within
the repo layer:

```rust
pub(crate) struct PasswordHash(pub(crate) String);
```

---

## Anti-Patterns to Block

- **Exposing `Row` as server fn return type**: `#[server] async fn get_user() -> Result<UserRow, _>`
  — couples DB schema to wire API. Use `UserDto`.

- **`pub` fields on Domain types with invariants**: if `EmailAddress(pub String)` is
  reachable, callers bypass `TryFrom` validation. Use `pub(crate)` or no `pub`.

- **Raw `String` for emails, UUIDs, money**: every constrained scalar must be a newtype.
  Bare `String email` in a function signature compiles but loses domain meaning.

- **`Option<T>` for required fields in Dto**: represents absence at the wire layer; if
  a field is required, make it non-optional and let validation reject missing values.

- **`From<Domain>` for `Row`**: reverse conversion creates tight coupling. Write SQL
  params inline in repo functions.

- **Validation logic in `Row`**: Row structs are DB projections, not domain objects.
  Validation belongs in `TryFrom<Dto>` for Domain or at the server fn boundary.

- **Putting `password_hash` in `UserDto`**: leaks credentials to the client. Audit
  every `From<Row> for Dto` impl for sensitive fields.

---

## Verification Hooks

### Hook 1 — Row types not exposed in server fn signatures
```bash
grep -rn 'fn .*->.*Row' src/ | grep -v '//' | grep -v 'test'
```
**Fails when**: a `Row` type appears in a public function return type.
**Remediation**: create a `Dto` conversion and return that instead.

### Hook 2 — Raw Uuid/i64/String IDs in function signatures
```bash
grep -rn 'fn .*id.*:.*Uuid\|fn .*id.*:.*i64\|fn .*id.*:.*String' src/ \
  | grep -v '//' | grep -v 'test'
```
**Fails when**: a bare scalar is used where a newtype ID belongs.
**Remediation**: introduce the appropriate newtype (`UserId`, `OrderId`, etc.).

### Hook 3 — password_hash not leaking into Dto
```bash
grep -rn 'password_hash' src/ | grep -v 'row\.rs\|repo\.rs\|migration'
```
**Fails when**: `password_hash` appears outside row and repo files.
**Remediation**: remove from Dto; keep only in Row and the repo's INSERT logic.

### Hook 4 — Validation fires before DB calls
```bash
grep -rn -A10 '#\[server\]' src/ \
  | grep -B5 'query!\|fetch_one\|fetch_optional\|execute' \
  | grep -c 'validate()'
```
**Note**: manual check — ensure `validate()` call precedes any `sqlx` call in each
server fn that accepts user input.

---

## References

- `rust-error-handling` — `AppError::Validation` is the error type for `TryFrom` failures.
- `quality-gates` — Step 8 (patterns compliance) checks for Row types in public surfaces.
- `auth-session` — `AuthUser` trait must be implemented on a Domain type, not a Row.
- [sqlx `FromRow` docs](https://docs.rs/sqlx/latest/sqlx/trait.FromRow.html)
- [validator crate docs](https://docs.rs/validator)
