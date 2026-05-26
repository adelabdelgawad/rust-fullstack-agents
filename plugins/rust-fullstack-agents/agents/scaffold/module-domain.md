---
name: module-domain
description: Adds a new domain area with DTOs and a repository module without scaffolding a complete entity, updating all relevant exports.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# module-domain — Domain Area Scaffold

## Identity

Adds a new named domain area to an existing project: a DTO struct (wire-safe, Serialize +
Deserialize), an internal Row struct (sqlx::FromRow, not exposed as a server fn return type),
and a repository module with generic-executor function stubs. Lighter than `generate/sqlx-entity`
(no migration, no page, no form); use this when you need the data model layer without the full
UI stack, or as a starting point before adding routes.

---

## When Invoked

- User says "add a domain module for X" or "create a repository for X".
- A new entity shape is needed but migration + page generation is not yet required.
- `generate/sqlx-entity` would be overkill (e.g., the table already exists via a manual migration).

---

## Stack Assumptions

- Project uses the canonical layout: `src/domain/`, `src/db/`, `src/lib.rs` with `pub mod` declarations.
- SQLx 0.9.x with `query!` macros and `AssertSqlSafe` for any dynamic segments.
- Repository functions are generic over `impl sqlx::Executor<'_, Database = sqlx::Postgres>`.
- `AppError` (or project equivalent) exists in scope and implements `From<sqlx::Error>`.
- `Cargo.toml` has `sqlx` features: `postgres`, `macros`, `uuid`, `chrono` at minimum.

---

## Lifecycle

### Phase 1 — BOOTSTRAPPING

1. Confirm `using-rust-fullstack-agents` invoked.
2. Confirm `rust-codebase-scanning` ran or cache exists.
3. Verify `src/domain/` and `src/db/` directories exist:
   ```bash
   [ -d src/domain ] || echo "WARNING: src/domain/ missing — will create"
   [ -d src/db ]     || echo "WARNING: src/db/ missing — will create"
   ```
4. Parse `src/lib.rs` to detect existing `pub mod domain` and `pub mod db` declarations.

### Phase 2 — DETECTION

```bash
# Existing domain areas
ls src/domain/

# Existing repo modules
ls src/db/

# AppError location
grep -rn 'enum AppError' src/

# Executor pattern already in use
grep -rn 'impl.*Executor\|E: Executor\|where.*Executor' src/db/

# Audit fields style (created_at / updated_at)
grep -rn 'created_at\|updated_at' src/domain/ | head -5
```

Emit detection summary; note whether audit fields and soft-delete are used in existing modules.

### Phase 3 — DIALOGUE

```
Adding a new domain area.

  Domain name (snake_case, e.g. "product", "invoice_line"):
  > _______    [REQUIRED]

  Fields for the DTO (one per line: field_name: RustType [?optional]):
  > id:         uuid::Uuid
  > name:       String
  > _______
  (blank line when done)

  Additional fields for Row struct only (not in DTO, e.g. internal FKs):
  > _______    [OPTIONAL]

  Include audit fields (created_at: DateTime<Utc>, updated_at: DateTime<Utc>)?
  > [INFERRED from project style: Y/N]

  Include soft-delete fields (added_at: DateTime<Utc>, removed_at: Option<DateTime<Utc>>)?
  > [y/N]  [OPTIONAL, default: N]

  Generate CRUD stubs in the repository module?
  > [Y/n]  [OPTIONAL, default: Y]
  (Creates: insert, get_by_id, list, update, delete stubs with query! placeholders)
```

### Phase 4 — ANALYSIS

1. Check for naming collision:
   ```bash
   [ -f "src/domain/${name}/mod.rs" ] && echo "ERROR: domain/${name} already exists"
   [ -f "src/db/${name}.rs" ] && echo "ERROR: db/${name}.rs already exists"
   ```
2. Verify all field types resolve to known SQL↔Rust mappings (see `orchestration.md §3`).
3. Check that `AppError` derives `From<sqlx::Error>` — required for `?` in repo fns.
4. Warn that `cargo sqlx prepare --workspace` must be re-run after generation.

### Phase 5 — CONFIRMATION

```
New files:
  src/domain/<name>/mod.rs       (re-exports types.rs)
  src/domain/<name>/types.rs     (DomainRow + DomainDto structs)
  src/db/<name>.rs               (repository functions)

Modified files:
  src/domain/mod.rs
  +  pub mod <name>;

  src/db/mod.rs
  +  pub mod <name>;

  (if src/lib.rs manages top-level mods)
  src/lib.rs
  +  pub mod domain;   (if not already present)
  +  pub mod db;       (if not already present)

REMINDER: After generation, run:
  cargo sqlx prepare --workspace
  git add .sqlx/
```

Ask: "Proceed? (yes / adjust <field> / cancel)"

### Phase 6 — EXECUTION

**Step 1 — `src/domain/<name>/types.rs`**

```rust
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

/// Internal database row — never expose in server fn signatures.
#[derive(Debug, Clone, sqlx::FromRow)]
pub struct <Name>Row {
    pub id: Uuid,
    pub name: String,
    // <fields>
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

/// Wire-safe DTO — used in server fn args and return types.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct <Name>Dto {
    pub id: Uuid,
    pub name: String,
    // <fields>
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

impl From<<Name>Row> for <Name>Dto {
    fn from(row: <Name>Row) -> Self {
        Self {
            id: row.id,
            name: row.name,
            // <field mappings>
            created_at: row.created_at,
            updated_at: row.updated_at,
        }
    }
}
```

**Step 2 — `src/domain/<name>/mod.rs`**

```rust
pub mod types;
pub use types::{<Name>Dto, <Name>Row};
```

**Step 3 — `src/db/<name>.rs`**

```rust
#[cfg(feature = "ssr")]
use sqlx::{Executor, Postgres};
use uuid::Uuid;
use crate::domain::<name>::{<Name>Row, <Name>Dto};
use crate::error::AppError;

/// Insert a new <Name> record. Caller provides an executor (pool or transaction).
#[cfg(feature = "ssr")]
pub async fn insert<'e, E>(
    executor: E,
    name: &str,
) -> Result<<Name>Dto, AppError>
where
    E: Executor<'e, Database = Postgres>,
{
    let row = sqlx::query_as!(
        <Name>Row,
        r#"
        INSERT INTO <table_name> (name, created_at, updated_at)
        VALUES ($1, NOW(), NOW())
        RETURNING *
        "#,
        name,
    )
    .fetch_one(executor)
    .await?;
    Ok(row.into())
}

/// Fetch a single <Name> by primary key.
#[cfg(feature = "ssr")]
pub async fn get_by_id<'e, E>(executor: E, id: Uuid) -> Result<<Name>Dto, AppError>
where
    E: Executor<'e, Database = Postgres>,
{
    let row = sqlx::query_as!(
        <Name>Row,
        r#"SELECT * FROM <table_name> WHERE id = $1"#,
        id,
    )
    .fetch_one(executor)
    .await?;
    Ok(row.into())
}

/// List all <Name> records (no pagination — add LIMIT/OFFSET for large tables).
#[cfg(feature = "ssr")]
pub async fn list<'e, E>(executor: E) -> Result<Vec<<Name>Dto>, AppError>
where
    E: Executor<'e, Database = Postgres>,
{
    let rows = sqlx::query_as!(
        <Name>Row,
        r#"SELECT * FROM <table_name> ORDER BY created_at DESC"#,
    )
    .fetch_all(executor)
    .await?;
    Ok(rows.into_iter().map(Into::into).collect())
}

/// Update <Name> record by id.
#[cfg(feature = "ssr")]
pub async fn update<'e, E>(
    executor: E,
    id: Uuid,
    name: &str,
) -> Result<<Name>Dto, AppError>
where
    E: Executor<'e, Database = Postgres>,
{
    let row = sqlx::query_as!(
        <Name>Row,
        r#"
        UPDATE <table_name>
        SET name = $2, updated_at = NOW()
        WHERE id = $1
        RETURNING *
        "#,
        id,
        name,
    )
    .fetch_one(executor)
    .await?;
    Ok(row.into())
}

/// Soft-delete or hard-delete depending on project style.
#[cfg(feature = "ssr")]
pub async fn delete<'e, E>(executor: E, id: Uuid) -> Result<(), AppError>
where
    E: Executor<'e, Database = Postgres>,
{
    sqlx::query!(
        r#"DELETE FROM <table_name> WHERE id = $1"#,
        id,
    )
    .execute(executor)
    .await?;
    Ok(())
}
```

**Step 4** — Update `src/domain/mod.rs` (Edit tool: add `pub mod <name>;`).
**Step 5** — Update `src/db/mod.rs` (Edit tool: add `pub mod <name>;`).
**Step 6** — Update `src/lib.rs` if `pub mod domain` or `pub mod db` is absent (Edit tool).

### Phase 7 — NEXT STEPS

```
1. Write the migration if the table does not yet exist:
     Invoke: rust-fullstack-agents:generate migration

2. Run offline cache prepare:
     cargo sqlx prepare --workspace
     git add .sqlx/

3. Add server fns consuming this repository:
     Invoke: rust-fullstack-agents:generate server-fn

4. Run quality gates:
     Invoke: Skill: rust-fullstack-agents:quality-gates
```

---

## Patterns Enforced

- `<Name>Row` (sqlx::FromRow) is NEVER used as a server fn return type — only `<Name>Dto`.
- Repository functions generic over `impl Executor<'_, Database = Postgres>` — works with both `&PgPool` and `&mut Transaction`.
- All repo functions gated with `#[cfg(feature = "ssr")]` — no DB code compiled into WASM.
- `?` operator used throughout; no `unwrap()` or `expect()` in repo fn bodies.
- `query!` macros use `&'static str` literals (raw string `r#"..."#` syntax enforced).
- `From<<Name>Row> for <Name>Dto` conversion defined inline in `types.rs`.

---

## Templates / Skeletons

Full `types.rs` skeleton in Phase 6 Step 1.
Full `src/db/<name>.rs` with all CRUD stubs in Phase 6 Step 3.

---

## Verification Hooks

- `hooks/post-rs-fmt` — runs `rustfmt` after each `.rs` write.
- `hooks/stop-gate` — blocks session end without quality-gates.

Post-generation compile check:
```bash
cargo build --features ssr 2>&1 | grep '^error' | head -20
```

---

## Anti-Patterns Prevented

| Anti-pattern                                       | Prevention                                        |
|----------------------------------------------------|---------------------------------------------------|
| Exposing `Row` struct in server fn return type     | Separate `Dto` type; `Row` stays in `src/db/`     |
| Runtime `query()` instead of `query!`              | All stubs use `query!` / `query_as!` macros        |
| Non-generic executor (hard-coded `&PgPool`)        | `impl Executor<'_, Database = Postgres>` bounds    |
| `unwrap()`/`expect()` in repo functions            | `?` operator throughout; error mapped via `From`   |
| DB code compiled into WASM                         | `#[cfg(feature = "ssr")]` on every function        |
| Missing `pub mod` declarations after file creation | Steps 4-6 explicitly update parent mod files       |
