---
name: batch-error-resolution
description: Resolve cascading Rust compiler errors in a single pass without intermediate rebuilds. Trigger keywords: cascade, multiple errors, cargo check, clippy errors, batch fix, compiler errors, 30 errors, type mismatch, missing trait, lifetime, From conversion, enum variant, exhaustive match, AppError. Auto-triggers on ANY cargo check or clippy output with 3 or more errors; on any structural change (new enum variant, trait rename, feature flag) that fans out errors across multiple files.
---

# Batch Error Resolution

## When to Use

- When `cargo check` or `cargo clippy` produces 3 or more errors.
- When a single structural change (new enum variant, trait rename, feature flag) causes
  errors across many files.
- When errors appear to be related (same type, same missing import, same lifetime).
- NOT for a single isolated error — diagnose and fix directly.
- NOT mid-way through a fix session — finish the current batch before starting another.

---

## Core Patterns

### The Load-Bearing Rule

**NEVER re-run `cargo check` or `cargo clippy` between individual fixes within a batch.**

Each intermediate rebuild burns time and produces a new error list that may differ from
what you just analyzed. Collect everything first, fix everything, then rebuild once.

---

### Process: COLLECT → ANALYZE → RESOLVE → VERIFY

#### Step 1 — COLLECT

Run exactly once. Capture every error and warning to a file.

```bash
cargo check --no-default-features --features=ssr 2>&1 | tee /tmp/errors.txt
# OR for clippy:
cargo clippy --no-default-features --features=ssr --all-targets -- -D warnings \
  2>&1 | tee /tmp/errors.txt
```

Do NOT fix anything yet. Read the full output. The primary error (the root cause) is
often near the END of the output — Rust emits causes before effects.

#### Step 2 — ANALYZE

Group every error by root cause. Common cascade categories:

| Root Cause | Cascade Pattern | Fix Target |
|---|---|---|
| Missing trait import in `lib.rs` | 30+ "method not found" errors across crate | Add `use` in one file |
| Wrong feature gate | "cannot find function/type" in feature-gated code | Fix `cfg` attribute |
| SQLx cache stale | `query!` macro compile errors across workspace | `cargo sqlx prepare` |
| Lifetime parameter rename | All generic call sites fail | Rename at definition |
| New enum variant without exhaustive match | Every `match` on that enum fails | Add arm to each match |
| `#[derive(Clone)]` missing | Every `.clone()` call on the type fails | Add derive to definition |
| Type changed from `T` to `Option<T>` | All `.field` accesses need `?` or explicit match | Fix all access sites |
| Newtype wrapper added | All construction sites fail | Update construction |
| Module renamed / moved | All `use` paths fail | Update paths |

Output of ANALYZE step:
```
Root causes identified:
  1. Missing `use crate::error::AppError;` in src/users/repo.rs (causes 12 errors)
  2. `UserRow` renamed to `UserRecord` — 3 files reference old name
  3. `SendEmail` missing `#[derive(Clone)]` — 5 clone call sites fail
```

#### Step 3 — RESOLVE

Fix in dependency order:
1. **Definitions first** — types, traits, derives, module declarations.
2. **Import sites second** — `use` statements, re-exports.
3. **Usage sites last** — call sites, match arms, field accesses.

Never fix a usage site before fixing its definition — the usage site error will resolve
automatically once the definition is correct.

```
Fix order for the example above:
  1. Add `#[derive(Clone)]` to `SendEmail` (definition)
  2. Rename `UserRow` → `UserRecord` in its definition file
  3. Update `use` paths for `UserRecord` in the 3 affected files
  4. Add `use crate::error::AppError;` to src/users/repo.rs
  (usage-site errors for clone and match arms now resolve automatically)
```

#### Step 4 — VERIFY

One rebuild. Check the result.

```bash
cargo check --no-default-features --features=ssr 2>&1 | tee /tmp/errors_after.txt
```

If errors remain:
- If they are NEW errors not in the original list: you introduced a regression. Treat
  as a new batch starting from COLLECT.
- If they are the SAME errors: the fix was incomplete. Re-analyze that root cause only.
- If count is < original: partial progress. Do NOT start applying partial fixes
  interactively — re-run ANALYZE on the remaining errors and fix all of them together.

---

### Common Rust Cascades (Reference)

#### Cascade 1 — Missing trait import

```
error[E0599]: no method named `validate` found for struct `CreateUserDto`
  --> src/users/handlers.rs:42:12
error[E0599]: no method named `validate` found for struct `CreateProductDto`
  --> src/products/handlers.rs:18:9
... (28 more)
```

**Root cause**: `use validator::Validate;` missing in the module that defines or uses
the derive. Add ONE import, all 30 errors resolve.

```rust
// At the top of the relevant module:
use validator::Validate;
```

#### Cascade 2 — Wrong feature gate

```
error[E0425]: cannot find function `leptos_axum::extract` in crate `leptos_axum`
  --> src/auth/server_fns.rs:15:29
error[E0425]: cannot find function `leptos_axum::redirect` in crate `leptos_axum`
  --> src/auth/server_fns.rs:22:5
```

**Root cause**: the file is compiled under `--features=hydrate` but contains SSR-only
code. Fix: gate the functions.

```rust
#[cfg(feature = "ssr")]
pub async fn login(email: String, password: String) -> Result<(), AppError> {
    // ...
}
```

OR ensure the file is only compiled under `ssr`:
```rust
// At top of file:
#![cfg(feature = "ssr")]
```

#### Cascade 3 — SQLx cache stale

```
error: error returned from database: column "display_name" does not exist
  --> src/users/repo.rs:34:5
  = note: this error originates in the macro `query_as!`
```

Appears after a migration adds/removes columns. Fix:
```bash
DATABASE_URL=postgres://... cargo sqlx prepare --workspace
git add .sqlx/
```

#### Cascade 4 — Lifetime parameter rename

```rust
// Before:
pub struct Repo<'a> { pool: &'a PgPool }

// After (renamed to 'db):
pub struct Repo<'db> { pool: &'db PgPool }
```

Every `Repo<'a>` at call sites fails. Fix: use `replace_all` across the codebase in one
edit pass, then verify once.

#### Cascade 5 — New `AppError` variant breaks match

Adding `AppError::RateLimit` to the enum breaks every `match err` that was exhaustive:

```
error[E0004]: non-exhaustive patterns: `AppError::RateLimit` not covered
  --> src/routes/users.rs:55:11
  --> src/routes/products.rs:33:11
  --> src/middleware/logging.rs:88:11
```

Fix: add `AppError::RateLimit => (StatusCode::TOO_MANY_REQUESTS, "rate limited")` to
the `IntoResponse` impl, then add the arm to each remaining match site.

> **Book anchor — ch09-02 Recoverable Errors with `Result`:** the `?` operator calls
> `From::from(e)` under the hood. Adding a `#[from]` variant to `AppError` is the
> idiomatic way to wire a new error source into this conversion chain — a single
> definition fix that collapses all call-site `map_err` repetitions into `?`.
> https://doc.rust-lang.org/book/ch09-02-recoverable-errors-with-result.html

---

### Output Format

Report the analysis before making any changes:

```
=== Batch Error Analysis ===

Total errors: 23
Total warnings: 4

Root Cause Groups:
  #1 (15 errors): Missing `use crate::jobs::SendEmail;` in src/main.rs
      Affected: src/main.rs:12, src/workers/mod.rs:3, ... (+13)
      Fix: add use statement to src/jobs/mod.rs re-export + src/main.rs

  #2 (6 errors): `UserRow` → `UserRecord` rename not propagated
      Affected: src/users/repo.rs, src/auth/backend.rs, src/admin/users.rs
      Fix: update 3 import paths

  #3 (2 errors): `SendEmail` missing Clone derive
      Affected: src/workers/email.rs:45, src/jobs/dispatch.rs:12
      Fix: add #[derive(Clone)] to SendEmail struct

Fix order: #3 (definition) → #2 (paths) → #1 (imports)
```

---

## Anti-Patterns to Block

- **Fixing errors one at a time with intermediate rebuilds**: wastes time; the error
  list changes each rebuild, making analysis invalid.

- **Fixing from top to bottom in the error output**: the first errors are often effects,
  not causes. Read bottom-up for the primary error.

- **Using `#[allow(...)]` to suppress cascade errors**: suppressing is not fixing.
  Downstream errors will resurface differently.

- **Renaming things with search-replace without verifying all references**: module renames
  must propagate to `mod` declarations, `use` paths, and `Cargo.toml` crate names.

- **Running `cargo fix --allow-dirty` blindly**: auto-fixes may apply the wrong
  resolution to ambiguous errors. Review the suggested fix category first.

---

## Forbidden Patterns

### Forbidden 1 — Fixing Errors One-at-a-Time With Intermediate Rebuilds

**Forbidden:** Running `cargo check` / `cargo clippy` more than twice (once for COLLECT,
once for VERIFY) in a single batch-fix session.

**Why:** Each intermediate build surfaces a new error list shaped by whichever earlier
errors have been resolved. Analysis done on the original list is invalidated; the agent
starts chasing a moving target, multiplying wall-clock time and risking incorrect root-cause
attribution.

**Fix:** COLLECT once, ANALYZE in full, RESOLVE all identified root causes, VERIFY once.

```bash
# Detector — count cargo check/clippy invocations in the current shell history
# More than 2 invocations before the session ends is a process violation.
# heuristic — only covers interactive shell sessions; agent tool-call rebuilds
# are not in shell history; this is a process-review aid, not a hard gate.
history | grep -cE 'cargo (check|clippy)'
```

---

### Forbidden 2 — `#[allow(...)]` to Bury Cascade Errors

**Forbidden:** Adding `#[allow(unused)]`, `#[allow(dead_code)]`, or any `#[allow(...)]`
attribute to silence errors that are part of a cascade.

**Why:** Suppression disguises the cascade as resolved. The root cause remains; downstream
errors resurface in a different form after the next structural change, often harder to trace.

**Fix:** Identify the root cause via ANALYZE and fix the definition — not the symptom.

```bash
# Detector
# heuristic — matches outer (#[allow(]) and inner (#![allow(]) attribute forms;
# a commented-out allow on the same line is excluded; rustc/clippy is the real gate.
grep -rEn '#!?\[allow\(' src/ | grep -v '//'
```

---

### Forbidden 3 — `cargo fix --allow-dirty` Without Prior Analysis

**Forbidden:** Running `cargo fix --allow-dirty` as the first response to a cascade
without completing the ANALYZE step.

**Why:** `cargo fix` applies the compiler's suggested resolution, which is often syntactically
correct but semantically wrong (e.g., inserting `.clone()` everywhere when the real fix is
adding `Copy`, or inserting `_` arms in match blocks when the real fix is a new `IntoResponse`
mapping).

**Fix:** ANALYZE the cascade first; apply `cargo fix` only for well-understood mechanical
fixes (import insertion, lint suggestions) confirmed correct by ANALYZE.

```bash
# Detector — flag any cargo fix call in the session
# heuristic — only covers interactive shell sessions; agent tool-call invocations
# are not in shell history; this is a process-review aid, not a hard gate.
history | grep 'cargo fix'
```

---

## Verification Hooks

### Hook 1 — Single rebuild after batch fix
After applying all fixes from ANALYZE, run exactly once:
```bash
cargo check --no-default-features --features=ssr 2>&1 | wc -l
```
**Target**: 0 errors. Any remaining errors start a new COLLECT phase.

### Hook 2 — SQLx cache freshness
```bash
cargo sqlx prepare --check --workspace 2>&1
```
**Fails when**: `.sqlx/` cache is stale after schema changes.
**Remediation**: `DATABASE_URL=... cargo sqlx prepare --workspace && git add .sqlx/`

### Hook 3 — Exhaustive match after enum change
```bash
# heuristic — matches common match-on-error patterns; not exhaustive; rustc/clippy is the real gate.
grep -rEn 'match.*err|match.*error|match.*AppError' src/ | grep -v '//'
```
**Manual check**: after adding an `AppError` variant, each match listed must have an arm
for the new variant.

### Hook 4 — No intermediate cargo check calls in agent output
This is a process check, not a shell hook. When reviewing agent actions: if the agent
ran `cargo check` more than once before finishing the batch, it violated the rule.
Count `cargo check` / `cargo clippy` invocations; there should be exactly 2
(one COLLECT, one VERIFY).

---

## Related Skills

- `rust-panic-vs-result` — when the cascade is caused by a structural shift from `panic!`
  to `Result` propagation (e.g., converting an infallible function to fallible), consult
  this skill before ANALYZE to establish the correct error-propagation target type.

## References

- `debug` — use for single-error investigation; switch to `batch-error-resolution` when
  error count reaches 3+.
- `quality-gates` — VERIFY step must pass quality-gates Step 2 (clippy) and Step 4
  (cargo check) before declaring the batch resolved.
- `rust-error-handling` — new `AppError` variants are the most common trigger for a
  match-exhaustiveness cascade.
- [rustc error index](https://doc.rust-lang.org/error_codes/error-index.html)
- [The Rust Book ch09-02 Recoverable Errors with `Result`](https://doc.rust-lang.org/book/ch09-02-recoverable-errors-with-result.html)
