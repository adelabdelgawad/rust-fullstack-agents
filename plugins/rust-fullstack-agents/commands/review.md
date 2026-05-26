---
description: Review code for quality, security, performance, pattern compliance, or hydration correctness using dedicated review agents.
argument-hint: "[quality|security|performance|patterns|hydration]"
---

# /rust-fullstack-agents:review

## Purpose
Dispatches to one of five dedicated review agents, each focused on a specific correctness
dimension.  Review agents are read-only: they produce findings and fix recommendations but
do not modify files.  Run after generation or before opening a PR.  The `patterns` subcommand
is a prerequisite for the `quality-gates` suite.

## Usage
`/rust-fullstack-agents:review [<subcommand>]`

## Subcommands
| Subcommand | Routes to | Description |
|---|---|---|
| `quality` | `agents/review/code-quality` | Idiomatic Rust, error propagation correctness, no `unwrap`/`expect` in library paths, derive hygiene |
| `security` | `agents/review/security` | Input validation, SQL injection via non-macro queries, session fixation, secret exposure, CSRF on mutations |
| `performance` | `agents/review/performance` | N+1 query detection, unnecessary clones, blocking calls in async context, oversized WASM includes |
| `patterns` | `agents/review/patterns-compliance` | Enforces project-specific patterns: Row/Dto separation, `AppError` returns, `query!` macros, FK indexes, server-fn encoding consistency |
| `hydration` | `agents/review/hydration` | Leptos hydration correctness: no `use_context` outside island boundaries, `#[server]` fn placement, `<Suspense>` wrapping of async reads |

## Workflow
1. **Select scope** — if no subcommand is given, the user is asked which dimension to review; if the word "all" is used, all five agents run sequentially.
2. **Scan** — confirm `rust-codebase-scanning` has run this session; invoke now if not.
3. **Invoke primary skill** — from the `using-rust-fullstack-agents` routing table for the selected dimension.
4. **Execute review agent** — agent reads relevant files and produces a structured findings report.
5. **Report** — each finding includes: file path, line range, severity (ERROR / WARNING / INFO), rule violated, and a concrete fix suggestion.
6. **No auto-fix** — review agents report only; use `/rust-fullstack-agents:generate` or direct editing to apply fixes, then re-run the review.

## Examples
```
/rust-fullstack-agents:review quality
```
Audits all `.rs` files for error propagation, missing `?` operators, incorrect derive sets,
and unused import warnings that clippy would surface.

```
/rust-fullstack-agents:review security
```
Checks for raw SQL string interpolation, unvalidated form inputs, exposed `DATABASE_URL` in
server fn responses, and missing CSRF tokens on state-mutating endpoints.

```
/rust-fullstack-agents:review performance
```
Identifies N+1 patterns in server fns (multiple sequential `SELECT` inside a loop), blocking
`std::thread::sleep` calls inside `tokio::spawn`, and large structs passed by value into
`Resource`.

```
/rust-fullstack-agents:review patterns
```
Checks every entity for Row/Dto separation, every `#[server]` fn for `AppError` return type,
every query for `query!` macro usage, and every FK column for an accompanying index.

```
/rust-fullstack-agents:review hydration
```
Audits Leptos component tree for hydration mismatches: `use_context` calls outside island
boundaries, `window()` / `document()` calls not guarded by `#[cfg(feature = "hydrate")]`,
and async resources not wrapped in `<Suspense>`.

## Auto-Chain
None — review is a read-only terminal command.  If findings are present, the user is
advised to run `/rust-fullstack-agents:generate` or edit manually, then re-run
`/rust-fullstack-agents:gate` to confirm the fixes pass.
