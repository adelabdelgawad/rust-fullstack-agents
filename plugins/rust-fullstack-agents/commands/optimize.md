---
description: Optimize for async performance, query efficiency, WASM bundle size, code cleanliness, or structural refactoring.
argument-hint: "[performance|queries|wasm|cleanup|refactor]"
---

# /rust-fullstack-agents:optimize

## Purpose
Dispatches to one of five optimize agents, each targeting a specific improvement axis.
Optimize commands read current code, measure or estimate the current cost, propose a
change, and then run quality-gates to confirm the improvement does not break correctness.

## Usage
`/rust-fullstack-agents:optimize [<subcommand>]`

## Subcommands
| Subcommand | Routes to | Description |
|---|---|---|
| `performance` | `agents/optimize/performance` | Async throughput: eliminate blocking calls in Tokio tasks, add connection-pool tuning, optimize server-fn latency |
| `queries` | `agents/optimize/query-optimization` | SQL efficiency: rewrite N+1 patterns, add missing indexes, convert raw loops to CTEs, use `RETURNING` to avoid round trips |
| `wasm` | `agents/optimize/wasm-bundle` | WASM bundle size: identify heavy deps included in hydrate target, convert large components to islands, prune unused features |
| `cleanup` | `agents/optimize/code-cleanup` | Dead code removal, redundant clones, excessive `Arc<Mutex<>>` nesting, unused Cargo features, format drift |
| `refactor` | `agents/optimize/refactoring` | Structural: extract repeated patterns into shared fns, consolidate error types, improve module boundaries, rename for clarity |

## Workflow
1. **Detect subcommand** — default to asking which axis if none provided.
2. **Scan** — confirm `rust-codebase-scanning` cache is fresh.
3. **Baseline** — agent documents the current state (query plan, bundle size estimate, or code pattern) before suggesting changes.
4. **Invoke skill** — primary skill(s) for the selected axis.
5. **Propose changes** — targeted diff, not a wholesale rewrite.
6. **Apply** — with user confirmation, apply the changes.
7. **Gate** — `quality-gates` runs the full suite to confirm no regressions.
8. **Report delta** — show before/after comparison (estimated bundle delta, query plan change, clippy warning count).

## Examples
```
/rust-fullstack-agents:optimize performance
```
Identifies a `std::thread::sleep` call inside a `tokio::spawn` closure, replaces it with
`tokio::time::sleep`, and checks for other blocking-in-async patterns across server fns.

```
/rust-fullstack-agents:optimize queries
```
Finds three server fns that run `SELECT * FROM orders WHERE user_id = $1` inside a loop,
rewrites to a single `SELECT * FROM orders WHERE user_id = ANY($1)` with a collected ID
vec, and verifies the `user_id` index exists.

```
/rust-fullstack-agents:optimize wasm
```
Audits `Cargo.toml` hydrate-target features, finds that `chrono` with `serde` is pulled
into the client bundle unnecessarily, moves the dependency to `ssr`-only, and estimates
the bundle-size reduction.

```
/rust-fullstack-agents:optimize cleanup
```
Removes unused `pub use` re-exports, eliminates three `#[allow(dead_code)]` annotations
by deleting genuinely dead functions, and consolidates two near-identical error enums into
one `AppError` with additional variants.

```
/rust-fullstack-agents:optimize refactor
```
Extracts a repeated pagination pattern from five server fns into a `Paginate<T>` wrapper
type, updates all call sites, and confirms the pattern aligns with the project's DTO
conventions.

## Auto-Chain
After every optimize subcommand that modifies source files:
1. `review/patterns-compliance` — confirms no patterns were broken by the refactor.
2. `/rust-fullstack-agents:gate` — full quality-gates suite.
3. Present results only after gate passes.
