---
name: sqlx-types
description: Map Postgres column types to correct Rust types with required Cargo features, use sqlx::types::Json<T> for JSONB, custom newtypes with sqlx::Type derive, and avoid the common UUID/decimal/timestamp footguns. Auto-triggers when adding new columns, defining FromRow structs, or mapping Postgres types to Rust.
---

# SQLx Types

## When to Use

Invoke before:
- Defining a `#[derive(sqlx::FromRow)]` struct with UUID, timestamp, decimal, or JSONB columns.
- Adding a new column type to a migration and needing the Rust mapping.
- Creating a newtype wrapper for a Postgres domain type.
- Choosing between `chrono` and `time` crates.
- Using typed `Json<T>` vs untyped `serde_json::Value` for JSONB columns.

## Core Patterns

### Pattern 1 — Postgres-to-Rust Type Map

Complete reference for Postgres → Rust mappings with required Cargo features:

```toml
# Cargo.toml — enable features for the types you use
sqlx = { version = "0.9", default-features = false, features = [
    "runtime-tokio",
    "tls-rustls-ring-webpki",
    "postgres",
    "macros",
    "migrate",
    "uuid",        # UUID ↔ uuid::Uuid
    "chrono",      # TIMESTAMPTZ ↔ chrono::DateTime<Utc>, etc.
    "json",        # JSONB/JSON ↔ serde_json::Value or sqlx::types::Json<T>
    "rust_decimal" # NUMERIC ↔ rust_decimal::Decimal
] }
uuid          = { version = "1", features = ["v4", "serde"] }
chrono        = { version = "0.4", features = ["serde"] }
rust_decimal  = { version = "1", features = ["serde-with-str"] }
serde_json    = "1"
```

| Postgres Type | Rust Type | Feature Flag |
|---|---|---|
| `UUID` | `uuid::Uuid` | `uuid` |
| `TIMESTAMPTZ` | `chrono::DateTime<chrono::Utc>` | `chrono` |
| `TIMESTAMPTZ` | `time::OffsetDateTime` | `time` |
| `TIMESTAMP` | `chrono::NaiveDateTime` | `chrono` |
| `TIMESTAMP` | `time::PrimitiveDateTime` | `time` |
| `DATE` | `chrono::NaiveDate` | `chrono` |
| `TIME` | `chrono::NaiveTime` | `chrono` |
| `BIGINT` / `INT8` | `i64` | (none) |
| `INTEGER` / `INT4` | `i32` | (none) |
| `SMALLINT` / `INT2` | `i16` | (none) |
| `BOOLEAN` | `bool` | (none) |
| `REAL` / `FLOAT4` | `f32` | (none) |
| `DOUBLE PRECISION` / `FLOAT8` | `f64` | (none) |
| `NUMERIC` / `DECIMAL` | `rust_decimal::Decimal` | `rust_decimal` |
| `NUMERIC` / `DECIMAL` | `bigdecimal::BigDecimal` | `bigdecimal` |
| `TEXT` / `VARCHAR` / `CHAR` | `String` | (none) |
| `BYTEA` | `Vec<u8>` | (none) |
| `JSONB` / `JSON` | `sqlx::types::Json<T>` | `json` |
| `JSONB` / `JSON` | `serde_json::Value` | `json` |
| `ARRAY` | `Vec<T>` where T maps above | corresponding feature |

### Pattern 2 — UUID

Always use `uuid::Uuid`, not `String`, for UUID columns:

```rust
use uuid::Uuid;

#[derive(Debug, sqlx::FromRow)]
pub struct User {
    pub id: Uuid,                    // UUID NOT NULL
    pub org_id: Uuid,                // UUID NOT NULL
    pub parent_id: Option<Uuid>,     // UUID NULL
}

// In queries — sqlx binds Uuid directly, no string conversion
let user = sqlx::query_as!(User,
    "SELECT id, org_id, parent_id FROM users WHERE id = $1",
    user_id as Uuid   // explicit cast when sqlx cannot infer
)
.fetch_optional(&pool)
.await?;
```

### Pattern 3 — Timestamps

Use `chrono::DateTime<Utc>` for `TIMESTAMPTZ`. Never use bare `TIMESTAMP` in new schemas
(no timezone → silent UTC-assumption bugs in application code).

```rust
use chrono::{DateTime, Utc};

#[derive(Debug, sqlx::FromRow)]
pub struct Record {
    pub id:         Uuid,
    pub created_at: DateTime<Utc>,   // TIMESTAMPTZ NOT NULL DEFAULT NOW()
    pub updated_at: DateTime<Utc>,   // TIMESTAMPTZ NOT NULL DEFAULT NOW()
    pub deleted_at: Option<DateTime<Utc>>, // TIMESTAMPTZ NULL
}

// Generating timestamps in Rust
let now: DateTime<Utc> = Utc::now();

// Inserting
sqlx::query!(
    "INSERT INTO records (id, created_at, updated_at) VALUES ($1, $2, $3)",
    Uuid::new_v4(), now, now
).execute(&pool).await?;
```

### Pattern 4 — Decimal / Numeric

Use `rust_decimal::Decimal` for money, prices, and any column that must not lose precision.
Never use `f64` / `f32` for financial values.

```rust
use rust_decimal::Decimal;
use rust_decimal::prelude::*;

#[derive(Debug, sqlx::FromRow)]
pub struct Product {
    pub id:    Uuid,
    pub price: Decimal,           // NUMERIC(19, 4) — never f64 for money
    pub tax:   Option<Decimal>,
}

// Constructing a Decimal
let price = Decimal::from_str("19.99").unwrap();
let tax   = Decimal::new(10, 2); // 0.10
```

### Pattern 5 — JSONB: Typed Json<T> vs serde_json::Value

Prefer `sqlx::types::Json<T>` when the shape is known — compile-time checked, typed access:

```rust
use sqlx::types::Json;
use serde::{Deserialize, Serialize};

#[derive(Debug, Serialize, Deserialize)]
pub struct Metadata {
    pub tags:   Vec<String>,
    pub source: String,
}

#[derive(Debug, sqlx::FromRow)]
pub struct Post {
    pub id:       Uuid,
    pub title:    String,
    pub metadata: Json<Metadata>,  // JSONB column — typed
}

// Access the inner type
let tags = post.metadata.tags.clone();

// sqlx::types::Json<T> also serializes on insert:
sqlx::query!(
    "INSERT INTO posts (id, title, metadata) VALUES ($1, $2, $3)",
    id, title,
    Json(Metadata { tags: vec!["rust".into()], source: "api".into() }) as Json<Metadata>
).execute(&pool).await?;

// Use serde_json::Value only when shape is truly unknown / varies per row
pub struct RawEvent {
    pub id:      Uuid,
    pub payload: serde_json::Value,  // JSON/JSONB — untyped
}
```

### Pattern 6 — Custom Types with sqlx::Type

For Postgres ENUM types or newtype wrappers:

```rust
// Postgres ENUM → Rust enum
#[derive(Debug, Clone, sqlx::Type, serde::Serialize, serde::Deserialize)]
#[sqlx(type_name = "user_status", rename_all = "snake_case")]
pub enum UserStatus {
    Active,
    Suspended,
    Deleted,
}

// Newtype wrapper around a primitive
#[derive(Debug, Clone, sqlx::Type)]
#[sqlx(transparent)]
pub struct UserId(pub Uuid);

// 0.9: PgHasArrayType is auto-generated for custom types.
// Opt out with:
#[derive(sqlx::Type)]
#[sqlx(no_pg_array, transparent)]
pub struct SecretToken(pub String);  // no ARRAY<secret_token> Postgres type
```

## Anti-Patterns to Block

- `f64` or `f32` for `NUMERIC` / money columns → precision loss; use `rust_decimal::Decimal`.
- `String` for `UUID` columns → no type safety, worse performance; use `uuid::Uuid`.
- Using `TIMESTAMP` (no timezone) in new tables → always use `TIMESTAMPTZ`.
- `serde_json::Value` for JSONB when the shape is known → use `Json<T>` for compile-time safety.
- Both `chrono` and `time` features enabled in the same crate without a clear reason →
  pick one; mixing causes `sqlx::Type` ambiguity for timestamp columns.
- Forgetting `#[sqlx(type_name = "...")]` on ENUM types → SQLx cannot round-trip the Postgres
  type name and the query will fail at runtime.
- `#[sqlx(transparent)]` missing on newtype wrappers → SQLx tries to treat the struct as a
  composite row type instead of delegating to the inner type.
- Enabling removed combined runtime+TLS features (`runtime-tokio-native-tls`, removed in 0.9)
  → split into `runtime-tokio` + `tls-native-tls` or `tls-rustls-ring-webpki`.

## Verification Hooks

```bash
# Detect f64/f32 fields on structs likely to hold money/price/amount
grep -rn 'f64\|f32' src/ | grep -i 'price\|amount\|cost\|balance\|total\|fee'

# Detect String used for UUID-named fields
grep -rn 'pub.*_id.*: String\|pub id: String' src/ | grep -v '// @not-uuid'

# Detect serde_json::Value on columns where a shape is likely known
grep -rn 'serde_json::Value' src/ | grep 'FromRow\|#\[sqlx\]'

# Detect removed combined runtime+TLS feature
grep -rn 'runtime-tokio-native-tls\|runtime-tokio-rustls\b' Cargo.toml

# Detect TIMESTAMP (without TZ) in migration files
grep -rn '\bTIMESTAMP\b' migrations/*.sql | grep -v 'TIMESTAMPTZ\|WITH TIME ZONE'
```

## References

- https://docs.rs/sqlx/latest/sqlx/postgres/types/index.html (full Postgres type reference)
- https://docs.rs/sqlx/latest/sqlx/types/struct.Json.html
- https://docs.rs/sqlx/latest/sqlx/derive.Type.html
- https://docs.rs/uuid/latest/uuid/
- https://docs.rs/rust_decimal/latest/rust_decimal/
- https://docs.rs/chrono/latest/chrono/
