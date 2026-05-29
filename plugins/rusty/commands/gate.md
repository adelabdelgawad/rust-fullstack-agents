---
description: Run the full quality-gates suite — fmt, clippy (ssr + hydrate), sqlx prepare check, migration lint, hydration lint, Rust correctness lints, patterns review, and cargo audit. Required before every commit or PR.
argument-hint: "(no arguments)"
---

# /rusty:gate

## Purpose
Executes all 11 quality-gate steps end-to-end against the current workspace.  Gate is
mandatory before committing or opening a PR.  If any step fails, gate exits with a BLOCK
status and lists the exact fix commands; it does not proceed to subsequent steps that
depend on the failed step.  Set `RUSTFA_FULL_GATE=1` to force all steps even when
earlier non-blocking steps warn.

## Usage
`/rusty:gate`

## Subcommands
No subcommands.  Gate always runs the full suite.

## Workflow
1. **Confirm scan** — ensure `rust-codebase-scanning` has run this session; invoke it now if not.
2. **Step 1 — fmt check** — `cargo fmt --all -- --check`; BLOCK on any formatting diff.
3. **Step 2 — clippy (ssr)** — `cargo clippy --features ssr -- -D warnings`; BLOCK on any warning.
4. **Step 3 — clippy (hydrate)** — `cargo clippy --features hydrate -- -D warnings`; BLOCK on any warning.
5. **Step 4 — cargo check** — `cargo check --all-targets`; BLOCK on any error.
6. **Step 5 — sqlx prepare check** — `cargo sqlx prepare --check`; BLOCK if `.sqlx/` is stale vs current queries.
7. **Step 6 — migration lint** — validates that every `.sql` file in `migrations/` has a valid UP block, a reversible DOWN block, and a unique timestamp prefix.
8. **Step 7 — hydration lint** — invokes `leptos-hydration-discipline` skill to scan for unguarded browser API calls and missing `<Suspense>` wrappers.
9. **Step 8 — Rust correctness lint** — runs D1–D10 detectors from `agents/review/rust-correctness`; BLOCK on ERROR findings.
10. **Step 9 — patterns review** — invokes `review/patterns-compliance` agent on all `.rs` files written or modified in the current session.
11. **Step 10 — cargo audit** — `cargo audit`; BLOCK on any `RUSTSEC` advisory with severity HIGH or CRITICAL.
12. **Step 11 — summary** — emit pass/fail table (one row per step); if all pass, output `GATE PASSED`; if any fail, output `GATE BLOCKED` with the list of failed steps and exact fix commands.

### RUSTFA_FULL_GATE=1 behaviour
When the environment variable `RUSTFA_FULL_GATE=1` is set, all 11 steps run even if an
earlier step fails (useful for collecting all failures at once in CI).  Without it, gate
stops at the first BLOCK and reports only that step.

### Summary table format
```
Step | Command                              | Status
-----|--------------------------------------|--------
 1   | cargo fmt --all -- --check           | PASS
 2   | cargo clippy --features ssr          | PASS
 3   | cargo clippy --features hydrate      | FAIL  ← error detail here
 4   | cargo check --all-targets            | BLOCKED (depends on step 3)
 5   | cargo sqlx prepare --check           | PASS
 6   | migration lint                       | PASS
 7   | hydration lint                       | PASS
 8   | Rust correctness lint                | PASS
 9   | patterns review                      | PASS
10   | cargo audit                          | PASS
11   | summary                              | GATE BLOCKED
```

## Examples
```
/rusty:gate
```
Runs all 11 steps.  If step 3 (clippy hydrate) fails with `unused import`, outputs the
exact `cargo clippy --features hydrate -- -D warnings` error, suggests removing the
import, and shows `GATE BLOCKED`.

```
RUSTFA_FULL_GATE=1 /rusty:gate
```
Runs all 11 steps regardless of intermediate failures; collects all failures into a single
summary table so all issues can be fixed in one pass.

## Auto-Chain
None — gate is the terminal verification step.  It is invoked as the final step of every
`generate`, `scaffold`, `optimize`, and `debug` (post-fix) chain.
