---
name: sqlx-migrations
description: Manage SQLx migrations with correct file naming, compile-time embedding via sqlx::migrate!, destructive DDL safety guards, and sqlx-cli workflow. Auto-triggers when creating or modifying database migration files or adding sqlx::migrate! to an application.
---

# SQLx Migrations

## When to Use

Invoke before:
- Creating a new migration file.
- Adding `sqlx::migrate!()` to application startup.
- Writing a migration that contains `DROP TABLE`, `DROP COLUMN`, `TRUNCATE`, or other
  destructive DDL.
- Setting up a CI pipeline that validates the migration cache.
- Choosing between compile-time embedding and `sqlx-cli` deploy-time approach.

## Core Patterns

### Pattern 1 — File Naming Convention

File names: `<timestamp>_<descriptive_name>.sql`

Timestamp format: `YYYYMMDDHHMMSS` (14 digits) or a monotonically increasing integer.

```
migrations/
  20260101000001_create_users.sql
  20260101000002_add_email_to_users.sql
  20260115093000_create_posts.sql
  20260120120000_add_post_indexes.sql
```

Generate via `sqlx-cli`:

```bash
sqlx migrate add create_users
# creates: migrations/20260101000001_create_users.sql (timestamp auto-set)

sqlx migrate add --reversible add_email_to_users
# creates: migrations/20260101000002_add_email_to_users.up.sql
#          migrations/20260101000002_add_email_to_users.down.sql
```

### Pattern 2 — Migration Strategy: Compile-Time Embedding

Recommended for single-binary deployments where migrations should run at startup.

```rust
// In main() or during pool initialization, before the router starts serving requests
sqlx::migrate!()  // default: looks in ./migrations relative to CARGO_MANIFEST_DIR
    .run(&pool)
    .await
    .expect("migrations failed");

// Custom migrations directory
sqlx::migrate!("db/migrations").run(&pool).await?;
```

This embeds all `.sql` files into the binary at compile time. The migration table
(`_sqlx_migrations`) is created automatically on first run.

### Pattern 3 — Migration Strategy: sqlx-cli at Deploy

Preferred for environments where schema changes must be reviewed separately from code deploys.

```bash
# Create a new migration
sqlx migrate add <name>

# Apply all pending migrations
sqlx migrate run --database-url "$DATABASE_URL"

# Revert the last applied migration (only if .down.sql exists)
sqlx migrate revert --database-url "$DATABASE_URL"

# Show migration status
sqlx migrate info --database-url "$DATABASE_URL"
```

Pick ONE strategy per project. Do not mix `sqlx::migrate!()` at startup with external
`sqlx migrate run` in CI — they share the same `_sqlx_migrations` table but the checksum
will mismatch if files change after embed.

### Pattern 4 — Destructive DDL Safety Guard

Any migration containing destructive DDL MUST include `-- @destructive` on its first line.
This satisfies the quality gate (step 6) and signals explicit intent to reviewers.

```sql
-- @destructive
-- Reason: removing deprecated legacy_token column; all consumers migrated to oauth_token

ALTER TABLE users DROP COLUMN legacy_token;
```

```sql
-- @destructive
-- Reason: archived; data exported to cold storage on 2026-01-15

DROP TABLE legacy_sessions;
```

Without `-- @destructive`, the migration safety grep fires and blocks the quality gate:

```bash
grep -rn 'DROP TABLE\|DROP COLUMN\|TRUNCATE\|ALTER TABLE.*DROP\|ALTER COLUMN.*DROP' \
  migrations/*.sql | grep -v '@destructive'
# Any output = BLOCK
```

### Pattern 5 — Up-Only vs Up+Down Migrations

Prefer **up-only** (forward-only) migrations. Down migrations are rarely applied in production
and add maintenance burden.

```sql
-- 20260101000001_create_users.sql (up-only, preferred)
CREATE TABLE users (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email       TEXT NOT NULL UNIQUE,
    display_name TEXT NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_users_email ON users (email);
```

Up+down pair when rollback capability is explicitly required:

```sql
-- 20260101000001_create_users.up.sql
CREATE TABLE users ( ... );

-- 20260101000001_create_users.down.sql
DROP TABLE users;  -- acceptable in .down.sql only; no @destructive needed in down files
```

### Pattern 6 — Adding Columns Safely (Zero-Downtime)

For tables with active traffic, add columns as nullable with defaults first:

```sql
-- 20260120000001_add_verified_to_users.sql
ALTER TABLE users ADD COLUMN email_verified BOOLEAN NOT NULL DEFAULT FALSE;
-- NOT NULL + DEFAULT is safe in Postgres 11+ (no full table rewrite)

-- For large tables on older PG: add nullable first, backfill, then add NOT NULL
ALTER TABLE users ADD COLUMN email_verified BOOLEAN;
-- (application deploy fills the column)
-- Then in a later migration:
-- ALTER TABLE users ALTER COLUMN email_verified SET NOT NULL;
```

### Pattern 7 — CI Validation

```bash
# In CI: verify migrations apply cleanly to a fresh DB
docker run --rm -d \
  -e POSTGRES_PASSWORD=postgres \
  -p 5432:5432 \
  --name ci-postgres \
  postgres:16-alpine

export DATABASE_URL="postgres://postgres:postgres@localhost/test_db"
sqlx database create
sqlx migrate run

# Optionally confirm no pending migrations remain
sqlx migrate info | grep -v 'Applied' | grep -v 'Version' | wc -l | xargs -I{} test {} -eq 0
```

## Anti-Patterns to Block

- Destructive DDL (`DROP TABLE`, `DROP COLUMN`, `TRUNCATE`, `ALTER TABLE ... DROP`) without
  `-- @destructive` marker → fails the quality gate migration safety check.
- Mixing compile-time `sqlx::migrate!()` with external `sqlx migrate run` in the same
  project → checksum conflicts; pick one strategy.
- Using non-timestamped filenames (e.g., `001_create.sql`) without ensuring strict monotonic
  ordering → safe if integers are truly monotonic, but `sqlx-cli` auto-timestamps are safer.
- Renaming or editing an already-applied migration file → changes the checksum; SQLx will
  refuse to run (`migrate!` panics; `sqlx migrate run` errors with checksum mismatch).
- Putting `DROP TABLE` in a `.up.sql` file without the `@destructive` marker even when the
  drop is intentional and appropriate → still requires the marker.
- Missing `sqlx::migrate!()` in integration tests → tests run against stale schema;
  always run migrations in test setup.

## Verification Hooks

```bash
# Detect destructive DDL without @destructive marker
grep -rn 'DROP TABLE\|DROP COLUMN\|TRUNCATE\|ALTER TABLE.*DROP\|ALTER COLUMN.*DROP' \
  migrations/*.sql | grep -v '@destructive'

# Detect migration files with edited content (checksum drift)
sqlx migrate info 2>/dev/null | grep 'MISMATCH\|checksum'

# List all migrations and their applied status
sqlx migrate info --database-url "$DATABASE_URL" 2>/dev/null || true

# Confirm migrations directory exists
[ -d migrations ] && ls -1 migrations/*.sql | wc -l || echo "WARN: no migrations/ directory"

# Detect sqlx::migrate! missing in main.rs / startup
grep -rn 'sqlx::migrate!' src/ || echo "WARN: sqlx::migrate! not found — migrations may not run at startup"

# Detect ambiguous strategy (both embedded and cli in use)
grep -rn 'sqlx::migrate!' src/ && grep -rn 'sqlx migrate run' .github/ scripts/ Makefile 2>/dev/null \
  && echo "WARN: both compile-time and cli migration strategies detected"
```

## References

- https://docs.rs/sqlx/latest/sqlx/macro.migrate.html
- https://docs.rs/sqlx-cli (sqlx-cli reference)
- https://github.com/launchbadge/sqlx/blob/main/sqlx-cli/README.md
- https://www.postgresql.org/docs/current/ddl-alter.html (zero-downtime DDL patterns)
