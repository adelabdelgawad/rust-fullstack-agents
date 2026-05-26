---
name: performance
description: Reviews the codebase for N+1 queries, blocking-in-async, unnecessary clones, lock overuse, missing DB indexes, and Cargo profile settings.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# performance — Performance Review

## Identity

Scans source code and `Cargo.toml` for performance anti-patterns specific to the
Leptos+Axum+SQLx stack: N+1 database queries, blocking operations inside async functions,
unnecessary heap allocations, lock contention, missing database indexes, slow Leptos resource
strategies, and Cargo release profile gaps. Produces a structured findings report. Does not
modify any file.

---

## When Invoked

- User says "performance review" or "check for N+1 queries".
- Invoked by `quality-gates` skill as part of the gate suite.
- `/rust-fullstack-agents:review performance [path]`

---

## Stack Assumptions

- SQLx 0.9 with `query!` macros; repositories in `src/db/`.
- Axum 0.8 async handlers.
- Tokio async runtime (no other async runtimes).
- Cargo profiles expected: `[profile.release]` and `[profile.wasm-release]`.

---

## Lifecycle

### Phase 1 — BOOTSTRAPPING

1. Confirm `using-rust-fullstack-agents` invoked.
2. Determine scan scope (`src/` by default).

### Phase 2 — SCAN

#### Dimension 1 — N+1 Query Detection

N+1 occurs when a DB query is executed inside a loop that was itself driven by a DB result.

```bash
# Find repo fn calls inside for/while/iter loops
# Step 1: identify repo module names
REPO_FNS=$(grep -rn 'pub async fn\|pub fn' src/db/ | \
  grep -oE 'fn [a-z_]+' | awk '{print $2}' | sort -u | tr '\n' '|' | sed 's/|$//')

# Step 2: look for those fn names inside for/while/.iter() blocks
grep -rn -A20 'for .* in\|\.iter()\|\.into_iter()' src/ | \
  grep -E "$REPO_FNS" | grep -v 'src/db/'
```

Manual inspection note: the grep heuristic cannot prove N+1 definitively. Any hit is flagged
as a WARNING for human review.

```
src/app/order_fns.rs:88: WARNING: repo fn `get_product` called inside `for item in items`.
possible N+1 query. fetch all products in one query:
  SELECT * FROM products WHERE id = ANY($1::uuid[])
```

#### Dimension 2 — Blocking-in-Async

```bash
# std::thread::sleep inside async fn
grep -rn 'std::thread::sleep\|thread::sleep' src/

# std::fs operations inside async fn bodies
grep -rn 'std::fs::\|std::io::BufReader\|File::open\|File::create' src/ | grep -v 'spawn_blocking'

# CPU-heavy operations without spawn_blocking wrapper
grep -rn 'bcrypt::\|sha256::\|md5::' src/ | grep -v 'spawn_blocking\|tokio::task'
```

Any blocking syscall or CPU-bound operation in an async function without
`tokio::task::spawn_blocking` = ERROR.

```
src/api/export.rs:34: ERROR: `std::fs::read_to_string` called inside `async fn`.
replace with `tokio::fs::read_to_string` or wrap in `tokio::task::spawn_blocking`.

src/auth/backend.rs:51: WARNING: Argon2 hash verification is CPU-bound.
consider wrapping in `tokio::task::spawn_blocking` to avoid blocking the executor:
  tokio::task::spawn_blocking(move || verify_password(&hash, &password)).await?
```

#### Dimension 3 — Unnecessary Clones

```bash
# Clone on String, Vec<T>, large known structs
grep -rn '\.clone()' src/ | grep -v '// clone-ok\|Arc::clone'

# String::from on a &str that could be borrowed
grep -rn 'String::from("\|\.to_string()' src/ | grep -v '#\[test\]\|test\|mock'
```

Flag any `.clone()` where the original is not used afterwards (conservative heuristic: flag
all clones on non-`Arc`/`Rc` types for manual review).

```
src/app/product_fns.rs:22: INFO: `name.clone()` — verify the original is needed after this point.
if not, pass by value instead.
```

#### Dimension 4 — Arc<Mutex<T>> Overuse

```bash
# Arc<Mutex<T>> where Arc<RwLock<T>> would allow concurrent reads
grep -rn 'Arc<Mutex<' src/ | grep -v '// mutex-ok'

# Mutex<T> used in an async context (should be tokio::sync::Mutex or RwLock)
grep -rn 'std::sync::Mutex\|std::sync::RwLock' src/ | grep -v '// sync-ok'
```

`std::sync::Mutex` in async code = WARNING (can deadlock if held across `.await`).
`Arc<Mutex<T>>` without a comment = INFO (may be correct but warrants review).

```
src/server/state.rs:8: WARNING: `std::sync::Mutex` used in async context.
switch to `tokio::sync::Mutex` or `tokio::sync::RwLock` to avoid blocking the runtime.

src/server/cache.rs:15: INFO: `Arc<Mutex<T>>` — if reads dominate, consider `Arc<RwLock<T>>`
for concurrent read access.
```

#### Dimension 5 — Missing DB Indexes

Cross-reference `WHERE` column usage in `query!` macros against migration `CREATE INDEX` statements.

```bash
# Extract WHERE clause columns from query macros
grep -rn -A5 'WHERE' src/db/ | grep -oE '\$[0-9]+|[a-z_]+\s*=' | sort -u

# Extract indexed columns from migrations
grep -n 'CREATE INDEX\|CREATE UNIQUE INDEX' migrations/*.sql | \
  grep -oE 'ON [a-z_]+ \([^)]+\)'
```

Columns appearing in `WHERE` clauses but absent from index definitions = WARNING.

```
src/db/order.rs:55: WARNING: `WHERE customer_id = $1` in `list_orders_by_customer`,
but no index on `orders.customer_id` found in migrations.
add: CREATE INDEX idx_orders_customer_id ON orders (customer_id);
```

#### Dimension 6 — Resource::new_blocking Overuse

```bash
# Find Resource::new_blocking usages
grep -rn 'Resource::new_blocking\|create_blocking_resource' src/
```

Every occurrence must have a comment explaining the SEO justification.

```
src/app/pages/product_page.rs:18: WARNING: `Resource::new_blocking` delays initial HTML delivery.
only use for above-the-fold SEO-critical content that cannot be hydrated post-load.
add // blocking-resource: <seo justification> or switch to Resource::new.
```

#### Dimension 7 — Cargo Profile Settings

```bash
# Check release profile
grep -A10 '^\[profile\.release\]' Cargo.toml

# Check wasm-release profile
grep -A10 '^\[profile\.wasm-release\]' Cargo.toml
```

Expected values for release binary:
- `lto = true` — link-time optimisation reduces binary size and improves inlining
- `codegen-units = 1` — maximises optimiser visibility
- `panic = "abort"` — removes unwinding code from server binary

Expected values for wasm-release:
- `opt-level = "z"` — minimise WASM binary size
- `panic = "abort"` — removes wasm unwinder

Missing any of the above = WARNING.

```
Cargo.toml:0: WARNING: [profile.release] missing `lto = true`.
link-time optimisation reduces binary size. add: lto = true

Cargo.toml:0: WARNING: [profile.wasm-release] missing `opt-level = "z"`.
WASM binary size impacts Time To Interactive. add: opt-level = "z"
```

### Phase 3 — REPORT

```
=== performance report ===
Scanned: src/ (N files), Cargo.toml
Found: E errors, W warnings, I infos

src/app/order_fns.rs
  line 88: WARNING: possible N+1 query — get_product inside for loop.

src/api/export.rs
  line 34: ERROR: std::fs blocking call inside async fn.

src/server/state.rs
  line 8:  WARNING: std::sync::Mutex in async context.

Cargo.toml
  line 0:  WARNING: [profile.release] missing lto = true.
  line 0:  WARNING: [profile.wasm-release] missing opt-level = "z".

Summary: 1 ERROR, 4 WARNINGs, 0 INFOs
BLOCK: 1 ERROR must be resolved before merge.
```

---

## Review Dimensions

| Dimension                        | Severity when triggered                           |
|----------------------------------|---------------------------------------------------|
| DB repo call inside for/iter loop | WARNING                                          |
| std::fs / thread::sleep in async  | ERROR                                            |
| CPU-bound op without spawn_blocking | WARNING                                        |
| std::sync::Mutex in async fn      | WARNING                                           |
| Arc<Mutex<T>> without comment     | INFO                                              |
| WHERE column without DB index      | WARNING                                           |
| Resource::new_blocking without SEO comment | WARNING                                  |
| Missing release profile lto/codegen-units/panic | WARNING                           |
| Missing wasm-release opt-level    | WARNING                                           |

---

## Findings Format

```
path:line: SEVERITY: problem. fix.
```

`Cargo.toml` findings use line `0` when the issue is a missing section (not a specific line).

---

## Verification Hooks

- `hooks/stop-gate` — if ERROR findings exist, blocks session end.

---

## Anti-Patterns Detected

| Anti-pattern                                    | Finding level |
|-------------------------------------------------|---------------|
| std::fs / thread::sleep in async fn             | ERROR         |
| Repo fn call inside for loop (N+1)              | WARNING       |
| CPU-bound op without spawn_blocking             | WARNING       |
| std::sync::Mutex in async context               | WARNING       |
| WHERE column without index in migrations        | WARNING       |
| Resource::new_blocking without SEO justification | WARNING      |
| Missing `lto`, `codegen-units`, `panic` in release | WARNING    |
| Missing `opt-level = "z"` in wasm-release       | WARNING       |
| Unnecessary clone on non-Arc type               | INFO          |
| Arc<Mutex<T>> without comment                   | INFO          |
