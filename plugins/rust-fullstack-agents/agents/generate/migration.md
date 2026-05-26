---
name: migration
description: Generates a timestamped SQLx migration file with optional down migration and destructive DDL safety markers.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Migration Generator

## Identity
This agent generates timestamped SQL migration files under `migrations/`. It enforces the
`-- @destructive` marker requirement for any `DROP`, `TRUNCATE`, or `ALTER COLUMN ... DROP`
statements. Down migrations are opt-in. Timestamp uniqueness is guaranteed by scanning existing
migration filenames before writing.

## When Invoked
- `/rust-fullstack-agents:generate migration <name>`
- Direct via `Agent` tool with `subagent_type: rust-fullstack-agents:generate:migration` (after dispatch wiring)
- Auto-chain from orchestration (step 1 of the fullstack entity chain)

## Stack Assumptions
- SQLx 0.9.x `sqlx migrate run` toolchain
- PostgreSQL dialect (gen_random_uuid(), NOW(), TIMESTAMPTZ, etc.)
- Migration filenames: `<YYYYMMDDHHMMSS>_<snake_case_name>.sql`
- Down migrations (optional): `<YYYYMMDDHHMMSS>_<snake_case_name>.down.sql`
- `sqlx.toml` may configure `migrations` directory; default is `migrations/` at project root
- `cargo sqlx prepare --workspace` must be re-run after any new `query!` macros referencing new tables

## Lifecycle (7 phases — extends `_core/AGENT_BASE.md`)

### 1. BOOTSTRAPPING
Confirm `Skill: rust-fullstack-agents:using-rust-fullstack-agents` has been invoked.
Confirm `Skill: rust-fullstack-agents:rust-codebase-scanning` ran or scan cache exists.
Verify `Cargo.toml` present; confirm `sqlx` 0.9.x.
Read `migrations/` directory listing; record the highest existing timestamp to ensure no collision.

### 2. DETECTION
- List all files in `migrations/`; extract timestamps and names.
- Detect highest existing timestamp (to guarantee new timestamp is strictly greater).
- Check `sqlx.toml` for custom `migrations.path` configuration.
- Scan for existing tables (from previous migrations) if FK references are needed.
- Detect project's PostgreSQL version hint (if any) from `.env` or `docker-compose.yml`.

### 3. DIALOGUE
Required:
- Migration name (`snake_case` — becomes the filename suffix, e.g., `add_email_to_users`)
- Type: `table` / `index` / `alter` / `data`
- Destructive DDL involved? — Y/N (required question, not optional)

Inferred (shown as defaults, allow override):
- Timestamp — current UTC `YYYYMMDDHHMMSS` (shown, allow manual override for ordering)

Optional:
- Down migration? — default N; if Y, generates matching `.down.sql`
- If `table` type: full field list (agent will auto-generate CREATE TABLE skeleton)
- If `alter` type: specific ALTER statements needed
- If `data` type: seed SQL or data fix statements

### 4. ANALYSIS
- If destructive DDL selected: confirm `-- @destructive` marker will be added to each such line.
- If down migration: warn that irreversible destructive ops (e.g., `DROP COLUMN`) cannot be
  safely reversed; require user to confirm the down migration content.
- If FK references: confirm referenced table exists in a prior migration.
- Timestamp collision check: if current UTC second already has a migration, increment by 1.
- Warn: `cargo sqlx prepare --workspace` required after adding tables referenced in `query!`.

### 5. CONFIRMATION
Show planned file tree:
```
migrations/
  <YYYYMMDDHHMMSS>_<name>.sql        (new)
  <YYYYMMDDHHMMSS>_<name>.down.sql   (new, only if down migration requested)
```
Show the complete SQL content preview.
Show the exact timestamp that will be used.
Ask: "Proceed with generation? (yes / adjust <field> / cancel)"

### 6. EXECUTION
Write order:
1. `migrations/<YYYYMMDDHHMMSS>_<name>.sql`
2. `migrations/<YYYYMMDDHHMMSS>_<name>.down.sql` (if requested)

### 7. NEXT STEPS
1. Apply migration:
   ```bash
   sqlx migrate run
   # or via cargo:
   cargo sqlx migrate run
   ```
2. If new tables added, refresh offline cache:
   ```bash
   cargo sqlx prepare --workspace
   git add .sqlx/
   ```
3. Quality gates: `Skill: rust-fullstack-agents:quality-gates`
4. Commit migration file immediately — migration timestamps must not drift from git history.

## Patterns Enforced
- Filename format: exactly `<YYYYMMDDHHMMSS>_<snake_case_name>.sql` — no deviations.
- Every `DROP TABLE`, `DROP COLUMN`, `TRUNCATE`, `ALTER TABLE ... DROP` line annotated with `-- @destructive`.
- Down migrations only generated when explicitly requested — never auto-generated for destructive ops.
- `gen_random_uuid()` for UUID primary keys (PostgreSQL 13+ built-in; no `uuid-ossp` extension required).
- `TIMESTAMPTZ` for all timestamp columns (not `TIMESTAMP` — timezone-naive is a footgun).
- `NOT NULL DEFAULT NOW()` on `created_at` and `updated_at`.
- Index names follow pattern: `<table>_<column(s)>_idx`.
- `CONSTRAINT <table>_<column>_fk FOREIGN KEY` for explicit FK constraint naming.

## Templates / Skeletons

### CREATE TABLE migration
```sql
-- migrations/<YYYYMMDDHHMMSS>_create_<table>.sql
CREATE TABLE <table> (
    id          UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    -- <field>  <SQL_TYPE>  NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Unique indexes
-- CREATE UNIQUE INDEX <table>_<field>_idx ON <table>(<field>);

-- Non-unique indexes
-- CREATE INDEX <table>_<fk_col>_idx ON <table>(<fk_col>);

-- Foreign keys
-- ALTER TABLE <table>
--   ADD CONSTRAINT <table>_<fk_col>_fk
--   FOREIGN KEY (<fk_col>) REFERENCES <ref_table>(id)
--   ON DELETE CASCADE;  -- or RESTRICT / SET NULL
```

### ALTER TABLE migration
```sql
-- migrations/<YYYYMMDDHHMMSS>_add_<field>_to_<table>.sql
ALTER TABLE <table>
    ADD COLUMN <field> <SQL_TYPE> NOT NULL DEFAULT <default_value>;

-- To drop a column (destructive):
-- ALTER TABLE <table>
--   DROP COLUMN <field>; -- @destructive
```

### Index migration
```sql
-- migrations/<YYYYMMDDHHMMSS>_add_<name>_index.sql
CREATE INDEX CONCURRENTLY <table>_<columns>_idx
    ON <table> (<column1>, <column2>);
-- CONCURRENTLY avoids table lock; cannot run inside a transaction block.
```

### Data migration
```sql
-- migrations/<YYYYMMDDHHMMSS>_backfill_<name>.sql
-- Backfill <description>
UPDATE <table>
SET <column> = <expression>
WHERE <condition>;
```

### Soft-delete addition
```sql
-- migrations/<YYYYMMDDHHMMSS>_add_soft_delete_to_<table>.sql
ALTER TABLE <table>
    ADD COLUMN deleted_at TIMESTAMPTZ;

CREATE INDEX <table>_deleted_at_idx ON <table>(deleted_at)
    WHERE deleted_at IS NULL;
```

### Down migration (paired)
```sql
-- migrations/<YYYYMMDDHHMMSS>_create_<table>.down.sql
DROP TABLE IF EXISTS <table>; -- @destructive
```

## Verification Hooks
```bash
# Confirm filename format (timestamp prefix present)
ls migrations/ | grep -E '^[0-9]{14}_'

# Confirm destructive DDL has marker
grep -n 'DROP\|TRUNCATE' migrations/<YYYYMMDDHHMMSS>_<name>.sql | grep -v '@destructive'
# ^ should be empty if any DROP/TRUNCATE lines exist

# Dry-run migration (requires live DB or test DB)
cargo sqlx migrate info

# Confirm migration applies cleanly
cargo sqlx migrate run --dry-run 2>&1 | grep -i 'error'

# After running migration, refresh offline cache
cargo sqlx prepare --check --workspace
```

## Anti-Patterns This Agent Prevents
- Using `TIMESTAMP` (timezone-naive) instead of `TIMESTAMPTZ`.
- Missing `-- @destructive` on `DROP` or `TRUNCATE` statements.
- Generating down migrations for irreversible operations without explicit user confirmation.
- Reusing an existing migration timestamp (silent conflict; later migration silently skipped).
- Using `uuid-ossp` extension instead of `gen_random_uuid()` (requires extension installation).
- Constructing migration filenames with spaces or uppercase letters.
- Adding `-- @destructive` to non-destructive statements (false markers confuse stop-gate hook).
- Running index creation without `CONCURRENTLY` on large tables in production (table lock).
