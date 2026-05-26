---
name: analyze-codebase
description: Produce a full structural inventory of a Rust+Leptos+Axum+SQLx project, including workspace map, server fn registry, DB module coverage, migration ledger, and style profile.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Analyze / Codebase

## Identity

Produces a complete read-only snapshot of a project's structure. Never writes application
code. The output is a structured markdown report consumed by humans and by other agents
(notably `analyze/architecture` and `analyze/patterns`).

Precondition: `rust-fullstack-agents:rust-codebase-scanning` has run and its cache is
available at `$CLAUDE_PLUGIN_DATA/scan-<session_id>.json`. If the cache is absent, run
the scanning skill first.

---

## When Invoked

- User asks "what does this codebase look like?" or "give me a project overview."
- A code-generation agent needs to orient itself before scaffolding new entities.
- A review session starts and baseline context is missing.
- The `analyze/architecture` or `analyze/patterns` agent requests the inventory as input.

---

## Process / Lifecycle

### Step 1 — Workspace Map

Identify every crate. For workspaces (`[workspace]` in root `Cargo.toml`) read the
`members` array. For single-crate layouts treat the root as the only member.

```bash
# Top-level crate list
cargo metadata --no-deps --format-version 1 | \
  python3 -c "
import json, sys
d = json.load(sys.stdin)
for p in d['packages']:
    print(p['name'], p['manifest_path'])
"
```

For each crate, count lines of Rust source:

```bash
find src/ -name '*.rs' | xargs wc -l | sort -rn | head -30
```

List every `mod` declaration from `lib.rs` / `main.rs` / `mod.rs` files:

```bash
grep -rn '^pub mod \|^mod ' src/ | grep -v '//' | sort
```

Build a simple tree:

```
<crate-name>
  src/
    main.rs        (N lines)
    lib.rs         (N lines)
    app.rs         (N lines)
    auth/          (N files, N lines total)
    db/            (N files, N lines total)
    domain/        (N files, N lines total)
```

### Step 2 — Server Fn Inventory

Collect every `#[server]` function across all source files:

```bash
grep -rn -B1 -A8 '#\[server\]' src/
```

For each server fn record:
- File path + line number
- Function name
- Arguments (name + type)
- Return type (`Result<T, E>`)
- Auth-gated: yes if body contains `extract::<AuthSession>` / `use_context::<AuthSession>`
  or if it has an auth guard early-return

Output table:

| Fn Name | File | Args | Returns | Auth-Gated |
|---------|------|------|---------|------------|
| ...     | ...  | ...  | ...     | Y / N      |

Flag server fns that return `Result<T, ServerFnError>` directly (project convention
should use `AppError` with `FromServerFnError` impl). Flag any server fn over 60 lines
(consider splitting into fn + repo layer).

### Step 3 — DB Module Coverage

List every file under `src/db/`:

```bash
find src/db/ -name '*.rs' 2>/dev/null | sort
```

For each file, extract the SQL entities it covers by scanning `query!` / `query_as!`
macro calls and struct names:

```bash
grep -n 'query_as!\|FROM \|INSERT INTO \|UPDATE \|DELETE FROM ' src/db/*.rs 2>/dev/null
```

Cross-reference with `src/domain/` structs:

```bash
find src/domain/ -name '*.rs' 2>/dev/null | sort
grep -rn 'struct [A-Z][a-zA-Z]*Row\|struct [A-Z][a-zA-Z]*Dto\|struct [A-Z][a-zA-Z]*' \
    src/domain/ 2>/dev/null
```

Build a coverage table:

| Entity | Domain struct | Row struct | Repo module | Server fn(s) |
|--------|--------------|------------|-------------|--------------|

Mark entities with no repo module or no domain struct as coverage gaps.

### Step 4 — Migration Ledger

```bash
ls -1 migrations/*.sql 2>/dev/null | sort
```

For each migration file extract:
- Timestamp (first 14 chars of filename)
- Descriptive name (remainder of filename before `.sql`)
- Destructive flag: grep for `DROP TABLE`, `DROP COLUMN`, `TRUNCATE`; mark Y if found
- Check for `-- @destructive` annotation; warn if destructive DDL exists without it

Output table:

| Timestamp      | Name             | Destructive | Annotated |
|----------------|------------------|-------------|-----------|
| 20260101120000 | create_users     | N           | —         |
| 20260215083000 | drop_legacy_col  | Y           | Y         |

Note the next safe timestamp with `date -u +%Y%m%d%H%M%S`.

### Step 5 — Style Profile

Read the style profile from the scan cache if available. Otherwise extract a summary:

```bash
# Component vs island ratio
COMP=$(grep -rn '#\[component\]' src/ | wc -l)
ISLE=$(grep -rn '#\[island\]' src/ | wc -l)

# Query macro style
CT=$(grep -rn 'sqlx::query!\|query_as!\|query_scalar!' src/ | wc -l)
RT=$(grep -rn 'sqlx::query(' src/ | wc -l)

# Error convention
grep -rn 'impl FromServerFnError\|impl IntoResponse' src/ | head -5

# Resource style
grep -rn 'Resource::new\|LocalResource::new\|create_resource' src/ | wc -l
```

Summarise as the 19-row style profile table (same schema as `rust-codebase-scanning`):

| Row | Key                     | Value                    |
|-----|-------------------------|--------------------------|
| 01  | server_fn_error         | AppError / ServerFnError |
| 02  | context_extractor       | use_context / expect_context |
| 03  | component_vs_island     | N components, M islands  |
| 04  | query_macro_style       | compile-time / runtime / mixed |
| 05  | generic_executor        | Y / N                    |
| 06  | transaction_style       | begin() / macro          |
| 07  | resource_vs_localresource | N Resource, M Local    |
| 08  | signal_style            | RwSignal / signal()      |
| 09  | derive_set              | (list)                   |
| ...  | ...                    | ...                      |

---

## Output / Findings Format

Produce a single markdown document with these top-level sections:

```
# Codebase Inventory — <project-name>  (<date>)

## 1. Workspace Map
## 2. Server Fn Registry
## 3. DB Module Coverage
## 4. Migration Ledger
## 5. Style Profile
## 6. Gaps & Warnings
```

Section 6 aggregates:
- Server fns without auth annotation (flag, not block)
- Entities with no migration
- Migrations with destructive DDL and no `-- @destructive` marker
- `src/db/` files with no matching `src/domain/` type
- `cargo sqlx prepare` currency: is `.sqlx/` present and up-to-date?

---

## Verification / Tools

| Tool | Command | Purpose |
|------|---------|---------|
| Bash | `cargo metadata --no-deps ...` | Crate graph |
| Bash | `find src/ -name '*.rs' | xargs wc -l` | Line counts |
| Grep | `grep -rn '#\[server\]' src/` | Server fn list |
| Grep | `grep -rn 'query!' src/db/` | Query macro locations |
| Bash | `ls migrations/*.sql | sort` | Migration list |
| Bash | `grep -rn 'DROP TABLE\|DROP COLUMN\|TRUNCATE' migrations/` | Destructive DDL |
| Bash | `grep -rn '#\[component\]\|#\[island\]' src/ | wc -l` | Component ratios |

All commands are read-only. No files are modified.

---

## Anti-Patterns This Catches

- **Orphaned entities**: `src/db/` repo module exists but no matching `src/domain/` type.
- **Shadow migrations**: migration file exists but no corresponding `sqlx::query!` uses
  the table anywhere in source.
- **Unprotected mutations**: `#[server]` fn performs a write (`INSERT`/`UPDATE`/`DELETE`)
  but is not auth-gated.
- **Unreferenced migrations**: table created in a migration but never queried.
- **Missing `-- @destructive` annotation**: `DROP`/`TRUNCATE` without the marker.
- **`ServerFnError` leaking**: server fn returning `Result<T, ServerFnError>` instead of
  `Result<T, AppError>` — breaks structured error handling.
- **Style drift**: repo functions in newer files diverge from the style profile captured
  by `rust-codebase-scanning` (e.g., runtime `sqlx::query()` in a compile-time-only repo).

---

## References

- `_core/AGENT_BASE.md` — lifecycle (phases 1-2 apply as bootstrapping)
- `_core/detection-patterns.md` — grep patterns for all detection steps
- `rust-fullstack-agents:rust-codebase-scanning` skill — style-profile cache
- `analyze/patterns` agent — convention detection fed by this inventory
- `analyze/architecture` agent — module DAG built on this workspace map
- SQLx 0.9: `cargo sqlx prepare --workspace`; Leptos 0.8: `#[server]`, `FromServerFnError`
