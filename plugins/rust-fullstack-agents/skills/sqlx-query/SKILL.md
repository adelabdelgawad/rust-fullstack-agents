---
name: sqlx-query
description: Write compile-time-verified SQLx 0.9 queries with correct macro selection, AssertSqlSafe for dynamic SQL, Executor-generic functions, and transaction/savepoint patterns. Auto-triggers when writing database query functions or using sqlx query macros.
---

# SQLx Query

## When to Use

Invoke before:
- Writing any `sqlx::query*!` macro call.
- Building a function that must work with both a pool and a transaction.
- Constructing dynamic SQL (runtime-built query strings).
- Using transactions with savepoints.
- Choosing between `query!`, `query_as!`, `query_scalar!`, `query_file!`.

## Core Patterns

### Pattern 1 — Macro Selection Guide

| Macro | Returns | Use when |
|---|---|---|
| `query!` | Anonymous struct (`.column_name`) | Quick fetch, shape varies, or single use |
| `query_as!` | Named struct | Reusable type, multiple call sites |
| `query_scalar!` | Single column (scalar) | `COUNT`, `EXISTS`, single-column aggregates |
| `query_file!` | Anonymous struct (from file) | Complex queries in separate `.sql` files |

All macros require `DATABASE_URL` at compile time OR a `.sqlx/` offline cache.

```rust
// query! — anonymous struct
let row = sqlx::query!("SELECT id, name FROM users WHERE id = $1", user_id)
    .fetch_one(&pool)
    .await?;
println!("{} {}", row.id, row.name);

// query_as! — named struct
#[derive(Debug, sqlx::FromRow)]
pub struct User {
    pub id: Uuid,
    pub name: String,
    pub email: String,
}

let user = sqlx::query_as!(User,
    "SELECT id, name, email FROM users WHERE id = $1",
    user_id
)
.fetch_one(&pool)
.await?;

// query_scalar! — single value
let count: i64 = sqlx::query_scalar!("SELECT COUNT(*) FROM users")
    .fetch_one(&pool)
    .await?;

// query_file! — SQL in a separate file (relative to CARGO_MANIFEST_DIR)
let rows = sqlx::query_file!("queries/list_active_users.sql")
    .fetch_all(&pool)
    .await?;
```

### Pattern 2 — Dynamic SQL with AssertSqlSafe (0.9 BREAKING)

In SQLx 0.9, runtime `query()` functions accept only `&'static str` or `AssertSqlSafe`.
Any runtime-constructed string MUST use `AssertSqlSafe`.

```rust
use sqlx::query;

// GOOD: literal string — 'static, no wrapper needed
let rows = sqlx::query("SELECT id FROM users WHERE active = true")
    .fetch_all(&pool)
    .await?;

// GOOD: dynamic SQL — must use AssertSqlSafe
async fn search_users(pool: &PgPool, filter: &str) -> sqlx::Result<Vec<User>> {
    // Validate/sanitize filter BEFORE constructing SQL
    let sql = format!("SELECT id, name FROM users WHERE {filter} ORDER BY name");
    sqlx::query_as::<_, User>(sqlx::query::AssertSqlSafe(sql))
        .fetch_all(pool)
        .await
}

// BAD: passes String directly — compile error in 0.9
let sql = format!("SELECT * FROM {} WHERE id = $1", table);
sqlx::query(&sql) // ← error: String does not implement SqlSafeStr
```

Note: prefer parameterized `query!` macros over dynamic SQL. Use `AssertSqlSafe` only when
query structure (table name, ORDER BY column) must vary at runtime. Never inject user input
directly into SQL — always parameterize values.

### Pattern 3 — Executor-Generic Functions

Use the `Executor` trait to write functions that work with `&PgPool`, `&mut PgConnection`,
and `&mut Transaction<Postgres>` without needing separate implementations.

```rust
use sqlx::{Executor, Postgres};

pub async fn find_user<'e, E>(executor: E, id: Uuid) -> sqlx::Result<Option<User>>
where
    E: Executor<'e, Database = Postgres>,
{
    sqlx::query_as!(
        User,
        "SELECT id, name, email FROM users WHERE id = $1",
        id
    )
    .fetch_optional(executor)
    .await
}

// Usable with all of these:
find_user(&pool, id).await?;
find_user(&mut conn, id).await?;
find_user(&mut *tx, id).await?;   // note: deref the transaction
```

### Pattern 4 — Transactions and Savepoints

```rust
pub async fn transfer_funds(
    pool: &PgPool,
    from_id: Uuid,
    to_id: Uuid,
    amount: Decimal,
) -> Result<(), AppError> {
    let mut tx = pool.begin().await?;

    // Use &mut *tx to deref the Transaction into a PgConnection reference
    sqlx::query!(
        "UPDATE accounts SET balance = balance - $1 WHERE id = $2",
        amount, from_id
    )
    .execute(&mut *tx)
    .await?;

    sqlx::query!(
        "UPDATE accounts SET balance = balance + $1 WHERE id = $2",
        amount, to_id
    )
    .execute(&mut *tx)
    .await?;

    tx.commit().await?;
    // If tx is dropped without commit → auto-rollback
    Ok(())
}

// Savepoints via nested begin()
async fn with_savepoint(tx: &mut Transaction<'_, Postgres>) -> sqlx::Result<()> {
    let mut sp = tx.begin().await?; // creates a SAVEPOINT
    sqlx::query!("INSERT INTO audit_log (event) VALUES ('test')").execute(&mut *sp).await?;
    sp.commit().await?; // RELEASE SAVEPOINT
    Ok(())
}
```

### Pattern 5 — fetch_one vs fetch_optional vs fetch_all

```rust
// fetch_one:      exactly 1 row; RowNotFound if 0 rows, error if >1
let user = sqlx::query_as!(User, "SELECT ... WHERE id = $1", id)
    .fetch_one(&pool).await?;

// fetch_optional: 0 or 1 row; None if not found (PREFER over fetch_one for lookups)
let user: Option<User> = sqlx::query_as!(User, "SELECT ... WHERE id = $1", id)
    .fetch_optional(&pool).await?;

// fetch_all:      0–N rows as Vec
let users: Vec<User> = sqlx::query_as!(User, "SELECT ... WHERE active = true")
    .fetch_all(&pool).await?;

// fetch (stream): large result sets — process row by row without loading all into memory
use futures::TryStreamExt;
let mut stream = sqlx::query_as!(User, "SELECT * FROM users").fetch(&pool);
while let Some(user) = stream.try_next().await? {
    process(user).await;
}
```

### Pattern 6 — FromRow Derive and Attributes

```rust
#[derive(Debug, Clone, sqlx::FromRow, serde::Serialize, serde::Deserialize)]
#[sqlx(rename_all = "snake_case")]
pub struct UserRow {
    pub id: Uuid,
    pub display_name: String,     // maps from "display_name" column
    #[sqlx(rename = "email_address")]
    pub email: String,            // maps from "email_address" column
    #[sqlx(default)]
    pub bio: Option<String>,      // NULL in DB → None; missing column → default
    #[sqlx(skip)]
    pub computed: String,         // not fetched from DB; populated manually
    #[sqlx(json)]
    pub metadata: serde_json::Value, // JSONB column deserialized via serde
    #[sqlx(flatten)]
    pub audit: AuditFields,       // flattens AuditFields columns into this struct
}

#[derive(Debug, Clone, sqlx::FromRow)]
pub struct AuditFields {
    pub created_at: chrono::DateTime<chrono::Utc>,
    pub updated_at: chrono::DateTime<chrono::Utc>,
}
```

## Anti-Patterns to Block

- Using runtime `sqlx::query(my_string)` without `AssertSqlSafe` in 0.9 → compile error;
  wrap with `sqlx::query::AssertSqlSafe(my_string)`.
- Injecting user input directly into format strings for `AssertSqlSafe` → always parameterize
  values with `$1, $2, ...`; dynamic SQL via `AssertSqlSafe` is only for structural variation.
- Using `fetch_one` where `fetch_optional` is more appropriate → `fetch_one` panics on empty;
  use `fetch_optional` for user-facing lookups and map `None` to `AppError::NotFound`.
- Not using `Executor`-generic signatures → forces callers to acquire a connection from the pool
  when they already have a transaction.
- Dropping a `Transaction` without explicit `commit()` or `rollback()` call inside a function
  that returns early → drop causes implicit rollback, which may be intended, but makes it
  harder to audit. Call `tx.rollback().await?` explicitly on error paths.
- Using `query_as!` without `#[derive(sqlx::FromRow)]` → compile error.
- Using `query!` macros without `.sqlx/` cache or live `DATABASE_URL` at build time → emit
  instructions to run `cargo sqlx prepare` first.

## Verification Hooks

```bash
# Detect runtime query strings not wrapped in AssertSqlSafe (0.9 breaking)
grep -rn 'sqlx::query\b\|sqlx::query_as\b\|sqlx::query_scalar\b' src/ \
  | grep -v 'query!\|query_as!\|query_scalar!\|query_file!\|AssertSqlSafe\|"[^"]*"'

# Detect fetch_one used for nullable lookups (should be fetch_optional)
grep -rn '\.fetch_one(' src/ | grep 'WHERE.*id\|WHERE.*email\|WHERE.*slug'

# Detect user input in format! strings passed to AssertSqlSafe
grep -rn 'AssertSqlSafe(format!' src/ | grep '{.*req\|{.*param\|{.*user\|{.*input'

# Confirm DATABASE_URL is set or .sqlx/ cache exists
[ -d .sqlx ] && echo ".sqlx/ cache present" || echo "WARN: .sqlx/ missing — run cargo sqlx prepare"
```

## References

- https://docs.rs/sqlx/latest/sqlx/macro.query.html
- https://docs.rs/sqlx/latest/sqlx/trait.Executor.html
- https://docs.rs/sqlx/latest/sqlx/struct.Transaction.html
- https://github.com/launchbadge/sqlx/blob/main/CHANGELOG.md (0.9 breaking: AssertSqlSafe)
