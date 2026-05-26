---
description: Debug errors, analyze logs, profile performance, or diagnose hydration mismatches — enforces root-cause-first discipline before proposing any fix.
argument-hint: "[error|compile|logs|performance|hydration|batch]"
---

# /rust-fullstack-agents:debug

## Purpose
Dispatches to dedicated debug agents or the `batch-error-resolution` skill.  Every debug
path enforces the REPRODUCE → INVESTIGATE → HYPOTHESIZE → FIX lifecycle: no fix is
proposed until the root cause is confirmed.  Guessing fixes without reproduction evidence
is an explicit violation.

## Usage
`/rust-fullstack-agents:debug [<subcommand>]`

## Subcommands
| Subcommand | Routes to | Description |
|---|---|---|
| `error` | `agents/debug/error-diagnosis` | Runtime panic or logic error: reproduce, read stack trace, identify root cause, propose targeted fix |
| `compile` | `batch-error-resolution` (skill) | Single or batch `rustc`/`cargo` compile errors: parse error codes, group by root cause, fix in dependency order |
| `logs` | `agents/debug/log-analysis` | Parse structured or unstructured logs to identify error patterns, timing spikes, and repeated failures |
| `performance` | `agents/debug/performance-profiling` | Profile async tasks, identify blocking calls, find N+1 queries, and measure WASM bundle contribution |
| `hydration` | `agents/debug/hydration-mismatch` | Diagnose Leptos SSR/hydration mismatches: component tree diff, `use_context` placement, `window` guard issues |
| `batch` | `batch-error-resolution` (skill) | Alias for `compile` — explicitly targets multi-error batches from `cargo check` or `cargo clippy` output |

## Workflow
1. **Identify subcommand** — if none given, ask whether the issue is a compile error, runtime error, or log anomaly.
2. **REPRODUCE** — confirm the user can reproduce the issue; if not, ask for the exact error message, file, and line.
3. **Invoke skill** — `debug` skill for all subcommands; `batch-error-resolution` for `compile`/`batch`.
4. **INVESTIGATE** — read relevant source files, error output, and logs without proposing fixes yet.
5. **HYPOTHESIZE** — state one specific root-cause hypothesis with evidence (file, line, reason).
6. **CONFIRM** — ask the user to confirm or provide counter-evidence before proceeding.
7. **FIX** — propose the minimal targeted fix; do not rewrite unrelated code.
8. **VERIFY** — after fix: confirm the error no longer appears; re-run `quality-gates` if source was modified.

## Examples
```
/rust-fullstack-agents:debug error
```
User provides a panic message. Agent reads the stack trace, opens the relevant file,
identifies the `unwrap()` on a `None` value, and proposes adding `?` with an `AppError`
variant rather than swapping to `expect()`.

```
/rust-fullstack-agents:debug compile
```
User pastes 12 `rustc` errors. `batch-error-resolution` skill groups them by root cause
(3 groups), orders fixes so upstream errors are resolved first, and proposes changes in
dependency order to avoid fix-loop thrash.

```
/rust-fullstack-agents:debug hydration
```
Agent compares SSR-rendered HTML with client-side component tree, identifies a
`use_context::<MyStore>()` call outside an `<IslandProvider>`, and proposes moving the
store access inside the island boundary.

```
/rust-fullstack-agents:debug performance
```
Agent analyzes a slow server fn, finds a `sqlx::query!` inside a `for` loop (N+1
pattern), and proposes a single `query!` with `IN ($1)` and a join.

```
/rust-fullstack-agents:debug logs
```
Agent parses a log file, identifies repeated `SQLSTATE 23505` unique-violation errors on
the `users.email` column, and proposes an upsert pattern or a pre-check server fn.

## Auto-Chain
None — debug is a diagnostic command.  If a fix modifies source files, the agent will
automatically chain `/rust-fullstack-agents:gate` to verify the fix does not introduce
regressions before declaring the issue resolved.
