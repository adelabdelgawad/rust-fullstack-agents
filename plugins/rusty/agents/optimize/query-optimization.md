---
name: optimize-query-optimization
description: Optimise PostgreSQL queries in a SQLx 0.9 project via EXPLAIN ANALYZE, missing-index detection, N+1 elimination, keyset pagination migration, and partial-index creation for soft-deleted rows.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Optimize / Query Optimization

## Identity

Targets database query performance specifically. Uses `EXPLAIN ANALYZE` as the primary
diagnosis tool, combined with source-level analysis to detect N+1 patterns,
missing indexes, and inefficient pagination. All index changes are proposed as new
migration files — never applied directly to the database without a migration.

Precondition: `rust-codebase-scanning` cache is present. `DATABASE_URL` env var must
be set and Postgres must be reachable. Slow query evidence from `debug/performance-profiling`
or `debug/log-analysis` is expected as input.

---

## When Invoked

- `debug/performance-profiling` identifies SQL queries > 100ms.
- `debug/log-analysis` surfaces a slow span cluster with `sqlx=debug`.
- New table has no indexes beyond the PK; or pagination uses `OFFSET`.
- Code review finds a repo fn called inside a loop over a collection.

---

## Process / Lifecycle

### Step 1 — Collect Slow Queries

From log analysis or manual testing, obtain the actual SQL statements:

```bash
# Enable full query logging
RUST_LOG="sqlx=debug" cargo leptos serve 2>&1 | \
  grep -E 'SELECT|INSERT|UPDATE|DELETE|elapsed' | head -30
```

For each slow query, extract the SQL with parameter placeholders replaced by
representative values for `EXPLAIN ANALYZE`.

### Step 2 — EXPLAIN ANALYZE Workflow

Run `EXPLAIN ANALYZE` for each slow query:

```bash
psql "$DATABASE_URL" -c "
EXPLAIN (ANALYZE, BUFFERS, VERBOSE, FORMAT TEXT)
SELECT u.id, u.email, u.created_at
FROM users u
WHERE u.email = 'test@example.com'
AND u.deleted_at IS NULL;
"
```

Parse the output for:

Key plan nodes to flag:
- `Seq Scan` on large table with `Filter: rows removed` → missing index
- `Nested Loop` with high `rows=` estimate → N+1 or missing join index
- `Hash Join` with high memory batches → large working set, consider pagination

Record findings per query in a table:

| Query | Plan Node | Issue | Remedy |
|-------|-----------|-------|--------|
| `SELECT ... WHERE email = $1` | Seq Scan | missing index on `email` | `CREATE INDEX CONCURRENTLY` |
| Loop: `SELECT ... WHERE user_id = $1` | Seq Scan × N | N+1 | batch with `WHERE id = ANY($1::uuid[])` |

### Step 3 — Missing Index Detection

Scan `WHERE` clauses in all repo functions for columns that may lack indexes:

```bash
# Extract all WHERE clause columns from query! macros
grep -rn 'WHERE\|AND\|ORDER BY' src/db/ | \
  grep -v '^--\|//' | \
  sed 's/.*WHERE//; s/.*AND//' | \
  grep -oE '[a-z_]+\s*=' | sort -u
```

Cross-reference with existing migration files to find which columns are indexed:

```bash
grep -rn 'CREATE INDEX\|CREATE UNIQUE INDEX' migrations/ | \
  grep -oE 'ON [a-z_]+ \([^)]+\)' | sort
```

Columns that appear in `WHERE` clauses but have no index entry in migrations are
missing-index candidates.

For `deleted_at` columns (soft-delete pattern):

```bash
grep -rn 'deleted_at IS NULL\|removed_at IS NULL' src/db/ | head -10
```

A partial index is more efficient than a full index when most rows have `deleted_at IS NULL`:

```sql
CREATE INDEX CONCURRENTLY idx_users_email_active
    ON users (email)
    WHERE deleted_at IS NULL;
```

### Step 4 — N+1 Detection and Batch Fix

Detect repo fn calls inside loops:

```bash
# Server fns or handlers that call repo fns in a loop
grep -rn 'for.*in\|\.iter()\|\.map(' src/app/ src/server_fns/ 2>/dev/null | head -10
```

Cross-reference with repo fn signatures:

```bash
# Single-item fetchers
grep -rn 'pub async fn get_\|pub async fn find_by_' src/db/ | head -20
```

If a single-item repo fn (e.g., `get_user_by_id(pool, id)`) is called inside an
iterator, it is an N+1 pattern.

Fix: add a batch variant using `WHERE id = ANY($1::uuid[])`. The `ids as _` cast
coerces `&[Uuid]` to Postgres `uuid[]`. Replace the loop with a single `.fetch_all`
call on the batch fn.

### Step 5 — Keyset Pagination Migration

Detect offset pagination:

```bash
grep -rn 'OFFSET\|\.offset(' src/db/ | head -10
grep -rn 'page:\|page_number:\|skip:' src/ | head -10
```

For tables expected to exceed 10k rows, migrate to keyset (cursor) pagination.
Replace `LIMIT $1 OFFSET $2` with `WHERE (created_at, id) < ($1, $2) ORDER BY
created_at DESC, id DESC LIMIT $3`. Keyset requires a composite index:

```sql
CREATE INDEX CONCURRENTLY idx_posts_keyset
    ON posts (created_at DESC, id DESC)
    WHERE deleted_at IS NULL;
```

Update the Dto to include cursor fields for the next page.

### Step 6 — SELECT * Audit

```bash
grep -rn 'SELECT \*\|select \*' src/db/ | head -10
```

With `query_as!`, SQLx maps all returned columns to struct fields at compile time. Using
`SELECT *` means:
- Any new column added to the table silently changes the result set
- No compile-time verification that the struct matches the query
- Potential over-fetching of columns not needed by the Dto

Fix: replace `SELECT *` with an explicit column list matching the `Row` struct fields.
This is enforced at compile time by `query_as!` — the macro will fail if column lists
diverge.

### Step 7 — Propose Migration Files

For each index to add, describe the migration content. Do not write the migration
directly — surface the migration content for the developer to confirm via the
normal AGENT_BASE Phase 5 confirmation flow if this is part of a generation session,
or as a code block for copy-paste if this is a pure optimisation session.

```sql
-- migrations/20260525120000_add_missing_indexes.sql
-- @description: Add indexes for email lookup and soft-delete filter on users table

CREATE INDEX CONCURRENTLY idx_users_email_active
    ON users (email)
    WHERE deleted_at IS NULL;

CREATE INDEX CONCURRENTLY idx_posts_keyset
    ON posts (created_at DESC, id DESC)
    WHERE deleted_at IS NULL;
```

Note: `CONCURRENTLY` avoids table lock during index build in production.

---

## Output / Findings Format

```
# Query Optimisation Report — <project-name>  (<date>)

## 1. Slow Queries   ## 2. EXPLAIN ANALYZE Findings
## 3. Missing Indexes  ## 4. N+1 Patterns
## 5. Pagination Audit  ## 6. SELECT * Occurrences
## 7. Proposed Migrations
## 8. Estimated Impact
```

Section 8 estimates:
- Adding an index on a 100k-row table lookup: Seq Scan (~50ms) → Index Scan (~0.1ms)
- N+1 elimination: N queries → 1 query (linear speedup with row count)
- Keyset vs offset at page 1000: O(1) vs O(1,000,000 rows scanned)

---

## Verification / Tools

| Tool | Command | Purpose |
|------|---------|---------|
| Bash | `psql "$DATABASE_URL" -c "EXPLAIN ANALYZE ..."` | Query plan |
| Bash | `RUST_LOG=sqlx=debug cargo leptos serve` | Live query logging |
| Grep | `grep -rn 'OFFSET' src/db/` | Offset pagination detection |
| Grep | `grep -rn 'SELECT \*' src/db/` | SELECT * audit |
| Grep | `grep -rn 'WHERE.*= ANY' src/db/` | Batch query verification |
| Bash | `grep -rn 'CREATE INDEX' migrations/ | sort` | Existing index inventory |

---

## Anti-Patterns This Catches

- **`OFFSET` on large tables**: cost grows linearly with page number; keyset pagination
  is O(1) and more accurate in concurrent-insert scenarios.
- **Single-item fetcher called in a loop**: N network round-trips to Postgres instead
  of 1; scales catastrophically with row count.
- **`SELECT *` with `query_as!`**: loses compile-time column verification; fetches
  columns the Dto does not need.
- **Missing index on `WHERE` filter columns**: Seq Scan on every query; unacceptable
  beyond ~10k rows.
- **No partial index for soft-deleted rows**: a full index on `email` includes all
  deleted users; `WHERE deleted_at IS NULL` partial index is smaller and faster.
- **Applying DDL without a migration file**: bypasses the migration ledger; breaks
  `cargo sqlx prepare` offline cache and makes schema history unreproducible.

---

## References

- `_core/AGENT_BASE.md` — lifecycle; migration file discipline
- `debug/performance-profiling` agent — feeds slow queries to this agent
- `debug/log-analysis` agent — SQL timing anomalies feed this agent
- SQLx 0.9: `query_as!`, `ANY($1::uuid[])`, `Executor` trait
- PostgreSQL: `EXPLAIN ANALYZE`, `CREATE INDEX CONCURRENTLY`, partial indexes
- Use The Index, Luke: https://use-the-index-luke.com/no-offset
