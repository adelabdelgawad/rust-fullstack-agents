---
name: analyze-patterns
description: Detect and record the 19-row coding-convention profile for a Leptos 0.8 + Axum 0.8 + SQLx 0.9 project, feeding the style-profile cache used by all code-generation agents.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Analyze / Patterns

## Identity

Scans source files and infers the project's established coding conventions across server
fns, components, repo functions, error handling, signal usage, and derive sets. Produces
the same 19-row style profile table that `rust-codebase-scanning` caches. Where the scan
cache already exists, this agent validates and extends it. All operations are read-only
except writing the updated cache.

This agent is the authoritative source for the style profile. Code-generation agents
MUST read from this cache before generating any new code — it is what keeps new files
consistent with the existing codebase.

---

## When Invoked

- First run in a session where no scan cache exists.
- Developer adds a significant batch of new files and the cache may be stale.
- Code review finds style inconsistencies and an audit is requested.
- `rust-codebase-scanning` is invoked (it delegates detailed pattern work here).
- `analyze/codebase` reports style drift between modules.

---

## Process / Lifecycle

### Step 1 — Server Fn Signature Style

Collect a representative sample of at least 5 server fn signatures:

```bash
grep -rn -A10 '#\[server\]' src/ | head -80
```

Detect:
- **Return type convention**: `Result<T, AppError>` vs `Result<T, ServerFnError>`
  (project-specific error type is strongly preferred)
- **Context extractor style**: `use_context::<T>()` vs `expect_context::<T>()`
  (`expect_context` panics on missing context — note which is standard)
- **Arg encoding**: default `PostUrl` (form-encoded) vs explicit `Json` or `GetUrl`
- **Auth extraction pattern**: explicit `AuthSession` arg vs inner extraction

```bash
# Context extractor style
grep -rn 'use_context::\|expect_context::' src/ | head -10

# Encoding attribute
grep -rn '#\[server(encoding' src/ | head -5
```

Profile rows 01-04:

| Row | Key                  | Detected Value                     |
|-----|----------------------|------------------------------------|
| 01  | server_fn_error      | AppError / ServerFnError           |
| 02  | context_extractor    | use_context / expect_context       |
| 03  | server_fn_encoding   | PostUrl / Json / GetUrl / mixed    |
| 04  | auth_extraction      | arg / inner / none                 |

### Step 2 — Component vs Island Ratio

```bash
COMP=$(grep -rn '#\[component\]' src/ | wc -l)
ISLE=$(grep -rn '#\[island\]' src/ | wc -l)
echo "components: $COMP / islands: $ISLE"
```

If islands > 20% of total, the project is in islands-first mode. Generation defaults
should prefer `#[island]` for interactive widgets and `#[component]` for layout/display.

Detect `<Suspense>` vs `<Transition>` usage: `grep -rn '<Suspense\b\|<Transition\b' src/ | wc -l`.

Profile rows 05-06:

| Row | Key                    | Detected Value                     |
|-----|------------------------|------------------------------------|
| 05  | component_vs_island    | N components, M islands (X% islands)|
| 06  | suspense_vs_transition | Suspense / Transition / mixed      |

### Step 3 — Error Type and Derive Sets

```bash
# Error enums
grep -rn -A40 'enum AppError\|enum DbError\|enum ServerError' src/ | head -60

# FromServerFnError impl location
grep -rn 'impl FromServerFnError' src/

# IntoResponse impl location
grep -rn 'impl IntoResponse for AppError\|impl.*IntoResponse' src/
```

Capture derives applied to `AppError`, `Row`, and `Dto` structs:

```bash
grep -rn -B5 'enum AppError' src/ | grep '#\[derive'              # AppError derives
grep -rn -B3 'struct [A-Z].*Row\b' src/db/ | grep '#\[derive'     # Row derives
grep -rn -B3 'struct [A-Z].*Dto\b' src/domain/ | grep '#\[derive' # Dto derives
```

Profile rows 07-09:

| Row | Key              | Detected Value                                      |
|-----|------------------|-----------------------------------------------------|
| 07  | error_type       | AppError (path: src/error.rs or src/errors.rs)      |
| 08  | row_derive_set   | Debug, Clone, sqlx::FromRow                         |
| 09  | dto_derive_set   | Debug, Clone, Serialize, Deserialize                |

### Step 4 — Repo Fn Generics and Query Macro Style

```bash
# Generic executor pattern
grep -rn 'impl Executor\|where.*Executor\|E: Executor\|<\x27_>.*Executor' src/db/ | head -10

# Compile-time query macros
CT=$(grep -rn 'sqlx::query!\|query_as!\|query_scalar!' src/ | wc -l)

# Runtime queries
RT=$(grep -rn 'sqlx::query(' src/ | wc -l)
echo "compile-time: $CT / runtime: $RT"
```

Transaction style:

```bash
grep -rn '\.begin()\|begin_transaction\|transaction(' src/db/ | head -10
```

Profile rows 10-12:

| Row | Key                  | Detected Value                           |
|-----|----------------------|------------------------------------------|
| 10  | generic_executor     | Y — `impl Executor<'_, Database=Postgres>` / N — `&PgPool` direct |
| 11  | query_macro_style    | compile-time / runtime / mixed           |
| 12  | transaction_style    | begin() + commit() / macro / none seen   |

### Step 5 — Resource vs LocalResource and Signal Patterns

```bash
grep -rn 'Resource::new\|create_resource\|LocalResource::new' src/ | wc -l
grep -rn 'RwSignal::new\|signal()\|Memo::new' src/ | wc -l
```

Profile rows 13-15:

| Row | Key                      | Detected Value                        |
|-----|--------------------------|---------------------------------------|
| 13  | resource_vs_localresource| N Resource, M LocalResource           |
| 14  | signal_style             | RwSignal::new / signal() tuple / mixed|
| 15  | memo_usage               | N Memo / N create_memo                |

### Step 6 — Pagination, Soft-Delete, and Audit Fields

```bash
# Keyset pagination pattern
grep -rn 'cursor\|last_id\|created_at.*WHERE\|id.*>\|id.*<' src/db/ | head -10

# Offset pagination (flag as anti-pattern for large tables)
grep -rn 'OFFSET\|\.offset(' src/db/ | head -10

# Soft-delete pattern
grep -rn 'deleted_at\|removed_at\|is_deleted' src/db/ src/domain/ | head -10

# Audit fields
grep -rn 'created_at\|updated_at' src/domain/ | wc -l
```

Profile rows 16-19:

| Row | Key                   | Detected Value                     |
|-----|-----------------------|------------------------------------|
| 16  | pagination_style      | keyset (cursor) / offset / none    |
| 17  | soft_delete_field     | deleted_at / removed_at / none     |
| 18  | audit_fields_standard | created_at + updated_at / partial / none |
| 19  | newtype_ids           | Y — UserId(Uuid) / N — raw Uuid    |

### Step 7 — Write Cache

If all rows are detected with sufficient confidence (> 70% of sample files consistent),
write the 19-row profile to the scan cache location and report that it was updated.

Report any rows where the codebase shows mixed conventions — these are "style drift"
warnings that the code-review agent should flag on new PRs.

---

## Output / Findings Format

```
# Pattern Profile — <project-name>  (<date>)

## Full 19-Row Style Profile Table
## Convention Drift Warnings
## Recommended Standardisation
```

Convention drift warnings: any row where < 70% of sampled files use the same convention
(e.g., 7 of 10 fns return `AppError`, 3 return `ServerFnError`). One actionable
standardisation suggestion per drift row, pointing to the majority convention.

---

## Verification / Tools

| Tool | Command | Purpose |
|------|---------|---------|
| Grep | `grep -rn '#\[server\]' src/` | Server fn detection |
| Grep | `grep -rn '#\[component\]\|#\[island\]' src/` | Component/island ratio |
| Grep | `grep -rn 'enum AppError' src/` | Error type location |
| Grep | `grep -rn 'impl Executor' src/db/` | Generic executor usage |
| Bash | `grep -rn 'query!' src/ | wc -l` | Compile-time macro count |
| Grep | `grep -rn 'Resource::new\|LocalResource' src/` | Resource patterns |
| Grep | `grep -rn 'RwSignal\|signal()' src/` | Signal style |

---

## Anti-Patterns This Catches

- **Mixed error types**: some server fns return `AppError`, others `ServerFnError` —
  makes client-side error handling non-uniform.
- **Raw `Uuid` / `String` IDs**: no newtype wrapper prevents passing a `UserId` where
  an `OrderId` is expected.
- **`LocalResource` for primary page data**: SSR returns nothing; client re-fetches —
  causes flash-of-empty-content and hydration warnings.
- **Offset pagination on large tables**: `OFFSET 10000` causes full table scan;
  keyset/cursor pagination is correct for SQLx 0.9 + Postgres.
- **Non-generic repo functions**: `(pool: &PgPool)` instead of `(executor: impl Executor<'_, Database=Postgres>)`
  — cannot be used inside transactions without duplication.
- **Inconsistent audit fields**: some entities have `created_at + updated_at`, others
  have neither — breaks uniform sorting and cache-invalidation strategies.
- **Mixed signal styles**: `RwSignal::new` and `signal()` (tuple API) coexist — pick
  one per project for readability.

---

## References

- `_core/AGENT_BASE.md` — lifecycle and scan-cache preconditions
- `_core/detection-patterns.md` — grep commands (canonical source)
- `rust-fullstack-agents:rust-codebase-scanning` skill — invokes this agent; reads output
- `analyze/codebase` agent — workspace map; feeds sample set for this agent
- `optimize/refactoring` agent — addresses drift warnings produced here
