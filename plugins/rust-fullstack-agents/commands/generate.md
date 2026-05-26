---
description: Generate code artifacts following Rust+Leptos+Axum+SQLx patterns — entities, pages, forms, server functions, handlers, migrations, jobs, websockets, auth, or Docker services.
argument-hint: "[entity|page|data-table|form|server-fn|axum-handler|migration|job|websocket|auth|docker-service|fullstack] <name>"
---

# /rust-fullstack-agents:generate

## Purpose
Invokes the appropriate `agents/generate/*` agent to produce pattern-correct code for a
single artifact or an entire stack layer. Every invocation runs `rust-codebase-scanning`
first (if not already cached for the session) to detect project-specific style, then chains
`review/patterns-compliance` and `quality-gates` post-generation before declaring done.

## Usage
`/rust-fullstack-agents:generate [<subcommand>] [<name>]`

## Subcommands
| Subcommand | Routes to | Description |
|---|---|---|
| `entity` | `agents/generate/sqlx-entity` | Full CRUD stack: timestamped migration + domain Row/Dto + repository + server fns |
| `page` | `agents/generate/leptos-page` | Leptos route + view component + `Resource` for SSR data loading |
| `data-table` | `agents/generate/leptos-data-table` | Full table-page tree: server fn + `Resource` + `Suspense` + sortable/filterable table component |
| `form` | `agents/generate/leptos-form` | `<ActionForm>` component wired to a `ServerAction` + backing `#[server]` fn |
| `server-fn` | `agents/generate/server-fn` | Bare `#[server]` function(s) with proper encoding, `AppError` return, and offline-cache update |
| `axum-handler` | `agents/generate/axum-handler` | Plain Axum handler registered in the router with correct extractor usage |
| `migration` | `agents/generate/migration` | Timestamped SQL migration file (UP + DOWN) following project conventions |
| `job` | `agents/generate/background-job` | Apalis job struct + worker registration + optional cron schedule |
| `websocket` | `agents/generate/websocket` | Axum WebSocket endpoint with upgrade handler and message loop |
| `auth` | `agents/generate/auth-scaffold` | Full `tower-sessions` + `axum-login` wiring: user store, session layer, login/logout server fns |
| `docker-service` | `agents/generate/docker-service` | New service block added to `docker-compose.yml` with health check and volume declarations |
| `fullstack` | `agents/_core/orchestration` | 10-step multi-agent chain: migration → domain → repo → server fns → page → form → routes → mods → quality-gates → present |

## Workflow
1. **Detect intent** — match `<subcommand>` to the routing table above.
2. **Scan** — confirm `rust-codebase-scanning` has run this session; invoke it now if not.
3. **Dialogue** — the target agent asks the minimum set of questions needed to define the artifact (field list, encoding choice, etc.).  For `fullstack`, this builds the `SharedContext` object defined in `agents/_core/orchestration.md`.
4. **Invoke skill(s)** — primary skill(s) from the `using-rust-fullstack-agents` routing table fire before code is written.
5. **Generate** — files are written one discrete step at a time.  For `fullstack`, the 10-step progress ledger is displayed after each step.
6. **Post-chain** — `review/patterns-compliance` runs on every `.rs` file touched; violations are fixed before proceeding.
7. **Gate** — `quality-gates` runs the full suite (fmt, clippy ssr+hydrate, sqlx prepare --check, migration lint, hydration lint, patterns, audit).
8. **Present** — only after gate passes: show generated file paths and suggested next steps.

## Examples
```
/rust-fullstack-agents:generate entity product
```
Generates `migrations/<ts>_create_products.sql`, `src/domain/product.rs` (Row + Dto),
`src/db/product_repo.rs` (CRUD), and `src/app/product_fns.rs` (server fns), then runs gate.

```
/rust-fullstack-agents:generate page products
```
Generates `src/app/pages/products_page.rs` with a `Resource`-backed list view and registers
the `/products` route.

```
/rust-fullstack-agents:generate form product
```
Generates `src/app/forms/product_form.rs` with `<ActionForm>` and a `create_product` server fn.

```
/rust-fullstack-agents:generate job send_email
```
Generates the `SendEmail` apalis job struct, worker registration in `src/jobs/mod.rs`,
and an example `apalis::cron` schedule.

```
/rust-fullstack-agents:generate fullstack invoice
```
Runs the full 10-step orchestration chain for the `invoice` entity, displaying the progress
ledger after each step and blocking on quality-gates before presenting results.

## Auto-Chain
Post-generation chain fires automatically after every subcommand:
1. `review/patterns-compliance` — audits every `.rs` file written in this session.
2. Fix violations (agent-driven, not user-driven) if any found.
3. `/rust-fullstack-agents:gate` — full quality-gates suite.
4. Present results only if gate passes; otherwise surface failures and wait for user fixes.
