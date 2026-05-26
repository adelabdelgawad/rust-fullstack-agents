---
name: debug
description: Root-cause-first debugging for Rust+Leptos+Axum+SQLx projects. Four-phase discipline: Reproduce, Investigate, Fix, Verify. Trigger keywords: bug, error, panic, stack trace, unexpected behavior, crash, test failure, hydration mismatch, async stall, compile error.
---

# Debug — Root-Cause-First Discipline

## When to Use

- When any bug, panic, test failure, or unexpected behavior is reported.
- When a compile error cascade appears after a change.
- When a Leptos hydration mismatch occurs.
- When an async task appears to stall or deadlock.
- When a server fn returns an unexpected result.
- NOT for batch compile-error fixing — use `batch-error-resolution` for that.

---

## Core Patterns

### Phase 1 — REPRODUCE

**Gate: can reproduce the failure on demand before proceeding.**

Establish a reliable trigger:
- Exact input, URL, or action sequence.
- Environment: SSR vs hydrate, `ssr` feature vs `hydrate` feature, release vs debug.
- Exact error text — copy the full message, not a paraphrase.
- Rust panic location: file + line number from the backtrace.

Enable full backtraces before running:
```bash
RUST_BACKTRACE=full cargo run --features ssr 2>&1 | tee /tmp/debug.log
```

For server fn errors, check the server log, not the browser console — the browser only
sees the serialized error variant.

Checklist:
- [ ] Failure reproduces after `cargo clean` (rules out stale artifacts).
- [ ] Error text is captured verbatim.
- [ ] Environment is noted (OS, toolchain version via `rustup show`).

---

### Phase 2 — INVESTIGATE

**Gate: can explain WHY the failure occurs in one sentence before writing any fix.**

#### Read the FULL stack trace

```bash
RUST_BACKTRACE=full RUST_LOG=debug cargo test failing_test_name -- --nocapture
```

Do not truncate. The root cause is usually NOT the first frame — follow the stack until
you reach code you own.

#### Trace data flow from input to failure

For a server fn bug:
1. Start at the server fn signature — what are the input types?
2. Follow through repo call → SQL → Row → Dto conversions.
3. Identify where the actual value diverges from the expected value.

For a compile error:
```bash
cargo check --no-default-features --features=ssr 2>&1 | head -80
```

Collect ALL errors first. See `batch-error-resolution` if there are 3+.

#### Macro expansion for derive / proc-macro bugs

```rust
// If the error points at a #[derive(...)] or a query! macro:
```
```bash
cargo expand src/users/mod.rs 2>&1 | grep -A20 'impl From'
```

`cargo expand` shows what the proc macro actually generated. Many "mysterious" type
errors are mis-generated From impls or missing derive bounds.

#### Clippy for latent issues

```bash
cargo clippy --no-default-features --features=ssr --all-targets -- -D warnings
```

Clippy often surfaces the actual bug as a warning before the panic occurs at runtime.

#### SQLx macro errors

```bash
DATABASE_URL=postgres://... cargo sqlx prepare --check --workspace
```

If `query!` or `query_as!` macros fail to compile, the `.sqlx/` cache is stale. Regenerate:
```bash
DATABASE_URL=postgres://... cargo sqlx prepare --workspace
```

#### Rust-specific investigation tools

| Symptom | Tool |
|---|---|
| Async task hangs / deadlock | `tokio-console` (`TOKIO_UNSTABLE=1 cargo run`) |
| CPU hot path / slow code | `cargo flamegraph` |
| Hydration mismatch | see Hydration Checklist below |
| Type error cascade | `cargo check 2>&1` — read the PRIMARY error, not secondary notes |
| Lifetime error | add `+ '_` explicitly, then let compiler suggest the bound |
| Feature-gated code missing | check `#[cfg(feature = "ssr")]` vs `#[cfg(feature = "hydrate")]` |

#### Hydration Mismatch Checklist

Leptos panics with "cannot hydrate" or DOM mismatch when SSR and WASM render different HTML.

Causes (check in order):
1. `LocalResource` used instead of `Resource` — WASM gets empty, SSR has data.
2. `cfg!(target_arch = "wasm32")` inside `view!` — conditional removed on server.
3. `<table>` without `<tbody>` — browser auto-inserts `<tbody>`, WASM does not.
4. Non-deterministic data (timestamps, random IDs) rendered directly in SSR pass.
5. Time-zone sensitive formatting that differs between server and client locale.

Quick grep:
```bash
grep -rn 'cfg!(target_arch' src/ | grep -v '^Binary'
grep -rn 'LocalResource' src/ | grep -v '// @browser-only'
grep -rn '<table' src/ | grep -v '<tbody'
```

---

### Phase 3 — FIX

**Rule: minimal change at the root cause. Maximum 3 files changed.**

After identifying the root cause:
- Change only what is necessary.
- Do NOT paper over with `unwrap_or_default()`, silent `Result` discards, or type casts.
- Do NOT add a `.unwrap()` to silence a compile error — that moves a compile-time error
  to a runtime panic.
- Do NOT add `#[allow(clippy::...)]` as the fix — fix the underlying issue.

If the fix requires touching more than 3 files, the root cause analysis is incomplete.
Re-investigate.

```rust
// WRONG — papering over
let user = repo.find(id).await.unwrap_or_default();

// CORRECT — handle the error at root cause
let user = repo.find(id).await?.ok_or(AppError::NotFound)?;
```

---

### Phase 4 — VERIFY

**Gate: have evidence — not belief — that the fix works.**

```bash
# 1. Exact reproduction passes
cargo test failing_test_name -- --nocapture

# 2. Adjacent tests not broken
cargo test --no-default-features --features=ssr

# 3. Quality gates pass
cargo fmt --all -- --check
cargo clippy --no-default-features --features=ssr --all-targets -- -D warnings

# 4. If server fn was changed — run integration test or manual curl
curl -v http://localhost:3000/api/users/...
```

Do NOT declare the bug fixed until step 1 passes with observable output.

---

### 3+ Attempts Rule

If you have tried 3 or more fixes and the bug persists: **stop and re-investigate from
Phase 1**. You do not actually understand the root cause. Common reasons:
- The reproduction was flawed (intermittent, not the real trigger).
- The error message pointed at a symptom, not the cause.
- A different code path is executing than expected (check with `tracing::debug!`).

Add a `tracing::debug!` or `dbg!()` at the earliest possible point and log the exact
value that diverges from expectation.

---

## Anti-Patterns to Block

- **Fixing the first error in a cascade without reading the rest**: Rust compiler errors
  cascade; the primary error is at the bottom of the list with `cargo check`.

- **`unwrap_or_default()` to silence a type error**: hides the root cause; creates a
  silent wrong-value bug.

- **Guessing at the fix without a backtrace**: always run with `RUST_BACKTRACE=full`
  first.

- **Modifying prod data to reproduce a bug**: reproduce in dev/test environment with
  fixture data.

- **Adding `#[allow(unused)]` to pass clippy**: the unused item is likely the bug.

- **Declaring done after a green test without running quality-gates**: format or clippy
  may still fail.

---

## Verification Hooks

### Hook 1 — Backtrace available
```bash
RUST_BACKTRACE=1 cargo test 2>&1 | grep -c 'stack backtrace'
```
**Used during Phase 1/2**: confirms panic backtraces are captured.

### Hook 2 — tokio-console for async stalls
```bash
RUSTFLAGS="--cfg tokio_unstable" TOKIO_CONSOLE_BIND=127.0.0.1:6669 \
  cargo run --features=ssr 2>&1 &
tokio-console http://127.0.0.1:6669
```
**Use when**: a server fn or background job appears to hang with no error output.

### Hook 3 — Quality gates after every fix
```bash
cargo fmt --all -- --check && \
cargo clippy --no-default-features --features=ssr --all-targets -- -D warnings && \
cargo test --no-default-features --features=ssr
```
**Fails when**: any step exits non-zero.
**Must pass before declaring the bug resolved.**

### Hook 4 — No new unwrap/expect introduced
```bash
git diff HEAD src/ | grep '^\+' | grep -E '\.unwrap\(\)|\.expect\(' | grep -v '//'
```
**Fails when**: the fix introduces new `unwrap()` or `expect()` calls.
**Remediation**: use `?` and the appropriate `AppError` variant.

---

## References

- `batch-error-resolution` — when Phase 2 reveals 3+ cascading compile errors.
- `quality-gates` — Phase 4 verification must pass all 10 steps.
- `rust-error-handling` — correct pattern for replacing `unwrap()` with `?`.
- `dto-domain` — common source of hydration mismatches (Row exposed as wire type).
- [tokio-console docs](https://docs.rs/tokio-console)
- [cargo-flamegraph](https://github.com/flamegraph-rs/flamegraph)
