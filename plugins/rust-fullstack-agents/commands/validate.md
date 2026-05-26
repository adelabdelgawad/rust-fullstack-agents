---
description: Validate that an entity, server function architecture, hydration boundary, or quality-gates spec follows the project's architecture patterns.
argument-hint: "<entity-name> | server-fn-arch | hydration | quality-gates"
---

# /rust-fullstack-agents:validate

## Purpose
Performs a targeted architectural audit of a named entity, the entire server-fn surface,
the Leptos hydration boundary, or the quality-gates specification.  Unlike
`/rust-fullstack-agents:review`, validate checks structural conformance to defined
architecture rules — not code quality or security.  The `quality-gates` sub-action
audits the spec itself; `/rust-fullstack-agents:gate` executes it.

## Usage
`/rust-fullstack-agents:validate <entity-name> | server-fn-arch | hydration | quality-gates`

## Subcommands
| Subcommand | Input | Routes to | Description |
|---|---|---|---|
| `<entity-name>` | Positional name (e.g., `product`) | `agents/review/patterns-compliance` | Checks that the named entity satisfies: Row/Dto separation, `sqlx::FromRow` on Row, `Serialize`+`Deserialize` on Dto, server fns return `AppError`, all queries use `query!` macros, FK columns have B-tree indexes |
| `server-fn-arch` | Keyword | `agents/review/patterns-compliance` | Audits every `#[server]` fn in the project for: `Serialize`/`Deserialize` args, `Result<_, AppError>` return, no `unwrap()`/`expect()` in the fn body, `FromServerFnError` wired on `AppError`, `use_context::<pool>()` usage (not direct DB access) |
| `hydration` | Keyword | `agents/review/hydration` | Runs the full `hydration` review agent: SSR/hydrate feature guards, `<Suspense>` wrapping, island boundaries, `use_context` placement |
| `quality-gates` | Keyword | `quality-gates` (skill, audit mode) | **Audits the quality-gates specification** — checks that all 10 gate steps are configured, that clippy targets include both `ssr` and `hydrate`, and that `sqlx offline` is wired in CI; does NOT execute the gates (use `/rust-fullstack-agents:gate` for that) |

## Workflow
1. **Parse argument** — determine whether the argument is a keyword (`server-fn-arch`, `hydration`, `quality-gates`) or an entity name.
2. **Scan** — confirm `rust-codebase-scanning` has run this session.
3. **Invoke skill** — `quality-gates` skill for entity and server-fn-arch; `leptos-hydration-discipline` for hydration.
4. **Execute** — the routed agent reads only the files relevant to the audit target.
5. **Report** — structured findings: PASS / FAIL per rule, file path, line number, and exact fix required.
6. **No auto-fix** — validate is read-only; apply fixes manually or via `/rust-fullstack-agents:generate`.

## Examples
```
/rust-fullstack-agents:validate product
```
Checks `src/domain/product.rs` and `src/db/product_repo.rs`: confirms `ProductRow` has
`#[derive(sqlx::FromRow)]`, `ProductDto` has `#[derive(Serialize, Deserialize)]`, all
four CRUD server fns return `Result<_, AppError>`, and the `products` migration has
an index on any FK column.

```
/rust-fullstack-agents:validate server-fn-arch
```
Scans every `#[server]` fn across the project, flags any that:
- Accept non-`Serialize` arguments
- Return `Result<_, String>` instead of `Result<_, AppError>`
- Call `unwrap()` / `expect()` directly
- Access the DB pool via `dotenvy::var` instead of `use_context::<DbPool>()`

```
/rust-fullstack-agents:validate hydration
```
Runs the `hydration` review agent: flags every `window()` / `document()` call not guarded
by `#[cfg(feature = "hydrate")]`, every async resource not wrapped in `<Suspense>`, and
every `use_context` call made from a non-island component on the server path.

```
/rust-fullstack-agents:validate quality-gates
```
Audits the quality-gates configuration (not execution): checks `Cargo.toml` clippy
target list, `.sqlx/` presence, and CI workflow for `--offline` flag presence.  Reports
which of the 10 gate steps are not yet wired.

## Auto-Chain
None — validate is a read-only terminal command.  Failures are reported with exact fix
commands; the user applies fixes and re-runs `/rust-fullstack-agents:gate` to confirm.
