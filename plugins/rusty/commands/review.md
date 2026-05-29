---
description: Review code for quality, security, performance, pattern compliance, hydration correctness, or language-level Rust correctness using dedicated review agents.
argument-hint: "[quality|security|performance|patterns|hydration|correctness]"
---

# /rusty:review

## Purpose
Dispatches to one of six dedicated review agents, each focused on a specific correctness
dimension.  Review agents are read-only: they produce findings and fix recommendations but
do not modify files.  Run after generation or before opening a PR.  The `patterns` subcommand
is a prerequisite for the `quality-gates` suite.

## Usage
`/rusty:review [<subcommand>]`

## Subcommands
| Subcommand | Routes to | Description |
|---|---|---|
| `quality` | `agents/review/code-quality` | Idiomatic Rust, error propagation correctness, no `unwrap`/`expect` in library paths, derive hygiene |
| `security` | `agents/review/security` | Input validation, SQL injection via non-macro queries, session fixation, secret exposure, CSRF on mutations |
| `performance` | `agents/review/performance` | N+1 query detection, unnecessary clones, blocking calls in async context, oversized WASM includes |
| `patterns` | `agents/review/patterns-compliance` | Enforces project-specific patterns: Row/Dto separation, `AppError` returns, `query!` macros, FK indexes, server-fn encoding consistency |
| `hydration` | `agents/review/hydration` | Leptos hydration correctness: no `use_context` outside island boundaries, `#[server]` fn placement, `<Suspense>` wrapping of async reads |
| `correctness` | `agents/review/rust-correctness` | Language-level Rust bug detection: `unwrap`/`panic` in production paths, lock-across-await, Rc/RefCell in async, non-exhaustive match, `unsafe` without SAFETY, needless clones, unchecked index |

## Workflow
1. **Select scope** — if no subcommand is given, the user is asked which dimension to review; if the word "all" is used, all six agents run sequentially.
2. **Scan** — confirm `rust-codebase-scanning` has run this session; invoke now if not.
3. **Invoke primary skill** — from the `using-rusty` routing table for the selected dimension.
4. **Execute review agent** — agent reads relevant files and produces a structured findings report.
5. **Report** — each finding includes: file path, line range, severity (ERROR / WARNING / INFO), rule violated, and a concrete fix suggestion.
6. **No auto-fix** — review agents report only; use `/rusty:generate` or direct editing to apply fixes, then re-run the review.

## Examples
```
/rusty:review quality
```
Audits all `.rs` files for error propagation, missing `?` operators, incorrect derive sets,
and unused import warnings that clippy would surface.

```
/rusty:review security
```
Checks for raw SQL string interpolation, unvalidated form inputs, exposed `DATABASE_URL` in
server fn responses, and missing CSRF tokens on state-mutating endpoints.

```
/rusty:review performance
```
Identifies N+1 patterns in server fns (multiple sequential `SELECT` inside a loop), blocking
`std::thread::sleep` calls inside `tokio::spawn`, and large structs passed by value into
`Resource`.

```
/rusty:review patterns
```
Checks every entity for Row/Dto separation, every `#[server]` fn for `AppError` return type,
every query for `query!` macro usage, and every FK column for an accompanying index.

```
/rusty:review hydration
```
Audits Leptos component tree for hydration mismatches: `use_context` calls outside island
boundaries, `window()` / `document()` calls not guarded by `#[cfg(feature = "hydrate")]`,
and async resources not wrapped in `<Suspense>`.

```
/rusty:review correctness
```
Runs the language-level Rust correctness detector suite (10 grep-based checks):
`.unwrap()`/`.expect()` outside tests, `panic!`/`todo!`/`unreachable!` in production
paths, `std::sync` lock guards held across `.await`, `Rc`/`RefCell` in async handler
code, for-index loops over slices, unchecked `[i]` index access, catch-all `_ =>` arms
on domain enums, `'static` used to silence borrowck, `unsafe` without `// SAFETY:`
comment, and `&Vec`/`&String` in public function signatures.

## Auto-Chain
None — review is a read-only terminal command.  If findings are present, the user is
advised to run `/rusty:generate` or edit manually, then re-run
`/rusty:gate` to confirm the fixes pass.
