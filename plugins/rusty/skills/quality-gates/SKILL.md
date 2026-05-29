---
name: quality-gates
description: Non-skippable 11-step verify chain for Rust+Leptos+Axum+SQLx projects. Covers fmt, clippy (ssr+hydrate), sqlx offline check, migration safety, hydration lints, Rust correctness lints, patterns review, and cargo audit. Blocks completion on any failure.
---

## Overview

This skill is the **specification** for the quality gate suite.

The `stop-gate` hook is the **executor** for the fast subset (steps 1, 2, 6, 7). It runs
automatically at the end of every assistant turn that touched Rust files.

The full suite (steps 1–11) runs when:
- The post-generation auto-chain fires after any `generate` command.
- The user invokes `/rusty:gate` directly.
- The `RUSTFA_FULL_GATE=1` environment variable is set (makes the Stop hook run all 11 steps).

No step may be skipped unless the skip condition documented below is met. Any failure blocks
the calling chain from declaring done until it is remediated.

---

## The 11-Step Gate

Run all steps in this exact order. Do not reorder.

### Step 1 — Format Check
```bash
cargo fmt --all -- --check
```
**Fails when**: any `.rs` file does not match `rustfmt` output.
**Remediation**: `cargo fmt --all`
**Skip**: never skippable.
**Stop-gate**: YES (part of fast subset).

---

### Step 2 — Clippy (SSR target)
```bash
cargo clippy --no-default-features --features=ssr --all-targets -- -D warnings
```
**Fails when**: any clippy lint fires at warning level or above.
**Remediation**: fix each warning. Common patterns:
- `unused variable` → prefix with `_` or use it
- `needless_return` → remove `return`
- `unwrap_used` → replace with `?` or proper error handling
- `clone_on_ref_ptr` → avoid cloning `Arc` unnecessarily
**Skip**: never skippable.
**Stop-gate**: YES (part of fast subset).

---

### Step 3 — Clippy (WASM/hydrate target)
```bash
cargo clippy \
  --no-default-features \
  --features=hydrate \
  --target wasm32-unknown-unknown \
  --all-targets \
  -- -D warnings
```
**Fails when**: any clippy lint fires on the WASM build.
**Skip condition**: `wasm32-unknown-unknown` target not installed. In that case, emit:
```
WARN: step 3 skipped — wasm32-unknown-unknown not installed.
Install with: rustup target add wasm32-unknown-unknown
```
Do not fail; warn and continue. Consider this a soft block (add to next-steps checklist).
**Stop-gate**: NO (slow; only in full suite).

---

### Step 4 — Cargo Check (SSR)
```bash
cargo check --no-default-features --features=ssr
```
**Fails when**: compilation fails with `features=ssr`.
**Remediation**: fix the compile error. Use `batch-error-resolution` discipline for
cascading errors (collect all errors first, fix in dependency order, single rebuild).
**Skip**: never skippable.
**Stop-gate**: NO (only in full suite; step 2 already catches most issues).

---

### Step 5 — SQLx Offline Check
```bash
cargo sqlx prepare --check --workspace
```
**Fails when**: the `.sqlx/` cache is stale (queries have changed since last `prepare`).
**Remediation**: `cargo sqlx prepare --workspace && git add .sqlx/`
**Skip condition**: `sqlx-cli` not installed. Emit:
```
WARN: step 5 skipped — sqlx-cli not installed.
Install with: cargo install sqlx-cli --features postgres
```
Warn and continue.
**Skip condition**: no `query!` macros in project (grep check). Skip silently.
**Stop-gate**: NO (only in full suite).

---

### Step 6 — Migration Safety Check
```bash
grep -rn \
  'DROP TABLE\|DROP COLUMN\|TRUNCATE\|ALTER TABLE.*DROP\|ALTER COLUMN.*DROP' \
  migrations/*.sql \
  | grep -v '@destructive'
```
**Fails when**: any migration file contains destructive DDL without the `-- @destructive`
marker on the first line of the file.
**Remediation**: add `-- @destructive` to the top of the migration file. This is an
intentional declaration that the migration is destructive; it does not prevent the migration
from running. It only satisfies the gate.
**Skip**: if `migrations/` directory does not exist, skip silently.
**Stop-gate**: YES (part of fast subset).

---

### Step 7 — Hydration Discipline Lint
```bash
# No cfg!(target_arch) inside view! blocks
grep -rn 'cfg!(target_arch' src/ | grep -v '^Binary'

# No <table> without <tbody> (inside view! macros)
grep -rn '<table' src/ | grep -v '<tbody\|<table>' | grep 'view!'

# No LocalResource in non-browser-only modules
grep -rn 'LocalResource::new\|create_local_resource' src/ \
  | grep -v '// @browser-only'

# No unwrap()/expect() inside #[server] bodies
grep -rn -A50 '#\[server\]' src/ \
  | grep -E '\.unwrap\(\)|\.expect\(' \
  | grep -v '//'
```
**Fails when**: any of the four grep patterns returns matches.
**Remediation** per violation:
- `cfg!(target_arch)` in `view!` → use server-rendered signals or `if cfg!(not(target_arch = "wasm32"))` outside the view.
- `<table>` without `<tbody>` → add `<tbody>` wrapper; otherwise Leptos hydration mismatches.
- `LocalResource` without `@browser-only` marker → use `Resource::new` for SSR-compatible loading; `LocalResource` is for browser-only sources only.
- `unwrap()`/`expect()` in `#[server]` → replace with `?` + appropriate `AppError` variant.
**Stop-gate**: YES (part of fast subset).

---

### Step 8 — Rust Correctness Lint
```bash
# D1: unwrap/expect outside tests
grep -rn '\.unwrap()\|\.expect(' src/ | grep -v '#\[cfg(test\|// allow-unwrap:'

# D2: panic!/unreachable!/todo! outside tests
grep -rn 'panic!\|unreachable!\|todo!\|unimplemented!' src/ | grep -v '#\[cfg(test\|// allow-panic:'

# D3: std::sync lock guard held across .await
for f in $(grep -rln 'std::sync::\(Mutex\|RwLock\)\|\.lock()\|\.write()\|\.read()' src/); do
  grep -qn '\.await' "$f" && echo "$f: possible lock-across-await"
done

# D9: unsafe without SAFETY comment
grep -rn 'unsafe {' src/ | grep -v '// SAFETY:'

# D7: catch-all on domain enums
grep -rn '_ =>' src/ | grep -v '#\[cfg(test\|// allow-wildcard:'
```
**Fails when**: D1 matches in production handler/service/worker code, or D9 matches anywhere.
**Remediation** per violation:
- `unwrap()`/`expect()` → replace with `?` + `AppError` variant.
- `panic!`/`todo!` in handlers/services → remove or convert to `Err(AppError::...)`.
- Lock-across-await → switch to `tokio::sync::Mutex`.
- `unsafe` without `// SAFETY:` → add the contract comment or remove the unsafe block.
- Catch-all `_ =>` on domain enum → add explicit arms for each variant.
**References**: `rust-panic-vs-result`, `rust-concurrency`, `rust-unsafe`, `rust-pattern-matching`,
`rust-ownership-borrowing`; full detector suite in `agents/review/rust-correctness`.
**Skip**: never skippable, but only runs in full suite (not fast subset).
**Stop-gate**: NO (only in full suite).

---

### Step 9 — Patterns Compliance Review
```
Invoke agent: review/patterns-compliance
Run on: all .rs files touched since last user message
```
**Fails when**: the patterns-compliance agent returns violations.
**Remediation**: fix each violation reported by the agent. Common patterns:
- Axum path syntax: `{id}` not `:id`
- `State<T>` not `Extension<T>` for app state
- `query!` macros not runtime strings for typed queries
- Error enum used consistently (no raw `String` errors)
**Skip**: never skippable, but only runs in full suite (not fast subset).
**Stop-gate**: NO (agent invocation; only in full suite).

---

### Step 10 — Security Audit
```bash
cargo audit
```
**Fails when**: any crate in the dependency tree has a known advisory.
**Remediation**: update the affected crate or add a `[advisories]` ignore entry in
`audit.toml` with a justification comment.
**Skip condition**: `cargo-audit` not installed. Emit:
```
WARN: step 10 skipped — cargo-audit not installed.
Install with: cargo install cargo-audit
```
Warn and continue. Note: skipping audit means security vulnerabilities may be unreported.
**Stop-gate**: NO (only in full suite).

---

### Step 11 — Release Build (Optional)
```bash
cargo leptos build --release
```
**Runs only when**: `RUSTFA_FULL_GATE=1` is set in the environment.
**Fails when**: the release build fails (often catches issues missed by `check`).
**Skip**: skipped by default to keep gate runtime under 30 seconds.
**Stop-gate**: NO.

---

## Output Format

Present results as a pass/fail table:

```
=== Quality Gates Result ===

 #  Step                         Status   Elapsed
 1  fmt --check                  PASS     0.8s
 2  clippy --features=ssr        PASS     12.4s
 3  clippy --target wasm32       WARN     skipped (target not installed)
 4  cargo check --features=ssr   PASS     8.1s
 5  sqlx prepare --check         PASS     3.2s
 6  migration safety             PASS     0.1s
 7  hydration lint               FAIL     0.1s
 8  rust correctness lint        PASS     0.2s
 9  patterns compliance          PASS     5.3s
10  cargo audit                  PASS     2.1s
11  leptos build --release       -        skipped (RUSTFA_FULL_GATE not set)

RESULT: FAIL

Failing step: 7 — hydration lint
Command:      grep -rn 'LocalResource::new' src/ | grep -v '@browser-only'
Output (first 3 lines of stderr):
  src/app/pages/dashboard_page.rs:42:  let data = LocalResource::new(|| fetch_user_data());
  src/app/pages/products_page.rs:18:   let list = LocalResource::new(|| fetch_products());
  ...

Remediation:
  Replace LocalResource::new with Resource::new for SSR-compatible data loading.
  Use LocalResource only for browser-API sources (geolocation, IndexedDB, etc.).
  Mark exceptions with // @browser-only comment.

Gate is BLOCKED. Fix failing step before declaring done.
```

---

## BLOCK Rule

If any step fails (excluding warned-skips), the quality gate returns `BLOCK`.

Consequences:
1. The calling auto-chain MUST NOT declare "done" or "complete".
2. The agent must surface the failing step, the exact command, and the first 3 lines of
   stderr (or the grep match).
3. The agent must present the remediation for the specific failure.
4. After the user applies fixes, the agent re-runs the failing step (and any steps that
   depend on it).
5. Full re-run of the suite is required only if the fix could affect earlier steps
   (e.g., a clippy fix might create a fmt difference).

Warned-skips (step 3 without wasm32, step 5 without sqlx-cli, step 9 without cargo-audit)
do NOT cause BLOCK. They add items to the next-steps checklist.

---

## Environment Variables

| Variable | Effect |
|---|---|
| `RUSTFA_FULL_GATE=1` | Runs all 11 steps including step 11 (release build). Makes Stop hook run full suite instead of fast subset. |
| `RUSTFA_SKIP_AUDIT=1` | Skips step 9 (`cargo audit`). Use only in environments without internet access. |
| `SQLX_OFFLINE=true` | Set this in your build environment to use `.sqlx/` cache without a live database. Required for Docker offline builds. |

---

## Fast Subset (Stop Hook)

The `stop-gate` hook runs these steps only (to keep the Stop hook under 5 seconds):
- Step 1: `cargo fmt --all -- --check`
- Step 2: `cargo clippy --no-default-features --features=ssr --all-targets -- -D warnings`
- Step 6: migration safety grep
- Step 7: hydration discipline greps

If `RUSTFA_FULL_GATE=1` is set, the Stop hook runs all 11 steps.

The full suite (steps 1–11) is run by the post-generation auto-chain and by
`/rusty:gate`.
