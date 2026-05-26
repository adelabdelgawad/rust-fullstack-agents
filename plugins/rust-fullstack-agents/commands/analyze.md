---
description: Analyze codebase structure, architecture, dependencies, or patterns — produces workspace inventory, server-fn coverage map, migration ledger, and module DAG.
argument-hint: "[codebase|architecture|dependencies|patterns|scanning]"
---

# /rust-fullstack-agents:analyze

## Purpose
Dispatches to one of four analyze agents or the `rust-codebase-scanning` skill to produce
an inventory of the current state of the project.  Analyze commands are read-only and
produce structured reports.  Running `analyze codebase` or `analyze scanning` also
refreshes the scan cache used by all generation commands.

## Usage
`/rust-fullstack-agents:analyze [<subcommand>]`

## Subcommands
| Subcommand | Routes to | Description |
|---|---|---|
| `codebase` | `agents/analyze/codebase` | Full workspace inventory: crate list, module structure, entity count, server-fn list, migration ledger, feature flags |
| `architecture` | `agents/analyze/architecture` | Layer DAG: how domain / repo / server-fn / component layers interconnect; detects layer violations |
| `dependencies` | `agents/analyze/dependencies` | Cargo.toml dependency audit: versions vs compatibility matrix, duplicate transitive deps, unused features, missing SQLx features |
| `patterns` | `agents/analyze/patterns` | Pattern coverage report: which entities have Row/Dto separation, which server fns return `AppError`, which FKs lack indexes |
| `scanning` | `rust-codebase-scanning` (skill) | Re-runs the full codebase scan and refreshes the session cache; use after structural changes |

## Workflow
1. **Detect subcommand** — default to `codebase` if none given.
2. **Invoke skill** — `rust-codebase-scanning` for `scanning`; the `rust-codebase-scanning` skill also fires for other subcommands if the cache is stale.
3. **Execute agent** — reads `Cargo.toml`, `Cargo.lock`, `src/`, `migrations/`, and `.sqlx/` as needed.
4. **Produce report** — structured Markdown output with tables; no files are modified.
5. **Cache update** — `codebase` and `scanning` subcommands update the session scan cache.

## Examples
```
/rust-fullstack-agents:analyze codebase
```
Outputs: workspace type (single-crate vs workspace), crate list, feature flags, entity
list with field counts, server-fn inventory, and migration ledger (applied vs pending).

```
/rust-fullstack-agents:analyze architecture
```
Draws the layer DAG and flags any component that imports directly from the DB layer
(bypassing the repository layer).

```
/rust-fullstack-agents:analyze dependencies
```
Reports Leptos/Axum/SQLx versions vs compatibility matrix, flags mismatched `ssr`/`hydrate`
features, and lists any `optional = true` dependencies that are never activated.

```
/rust-fullstack-agents:analyze patterns
```
Outputs a table of all entities and which architectural patterns they satisfy: Row/Dto
split, `AppError` return, `query!` macro usage, FK indexes, audit fields.

```
/rust-fullstack-agents:analyze scanning
```
Forces a fresh codebase scan regardless of cache age; prints a summary of what changed
since the last scan and updates the session cache.

## Auto-Chain
None — analyze is a read-only terminal command.  After `codebase` or `scanning`, the
refreshed cache is available to all subsequent generation commands in the session.
