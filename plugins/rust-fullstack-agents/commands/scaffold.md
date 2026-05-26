---
description: Scaffold new projects or modules — single-crate Leptos+Axum project, workspace variant, or domain/auth/jobs/Docker modules within an existing project.
argument-hint: "[project|workspace|module-domain|module-auth|module-jobs|docker] <name>"
---

# /rust-fullstack-agents:scaffold

## Purpose
Invokes the appropriate `agents/scaffold/*` agent to create a complete project skeleton
or add a first-class module to an existing project.  Scaffold operations write multiple
files atomically, register modules, and run quality-gates on the result.  For a new
project, the full Project Bootstrap Chain from `agents/_core/orchestration.md` fires.

## Usage
`/rust-fullstack-agents:scaffold [<subcommand>] [<name>]`

## Subcommands
| Subcommand | Routes to | Description |
|---|---|---|
| `project` | `agents/scaffold/project-leptos-axum` | Single-crate `cargo-leptos` / `start-axum` project with Axum server, Leptos app, SQLx pool setup, and `.env` template |
| `workspace` | `agents/scaffold/project-leptos-workspace` | Multi-crate Cargo workspace with separate `app`, `server`, and `shared` crates |
| `module-domain` | `agents/scaffold/module-domain` | Domain module: `src/domain/<name>.rs` (Row + Dto), repo skeleton, and error variant registration |
| `module-auth` | `agents/scaffold/module-auth` | Auth module: `tower-sessions` store, `axum-login` backend, `AuthUser` model, login/logout server fns, and session middleware wiring |
| `module-jobs` | `agents/scaffold/module-background-jobs` | Background-jobs module: `apalis` worker setup, `JobQueue` extractor, job table migration, and cron registration skeleton |
| `docker` | `agents/scaffold/docker-infrastructure` | Docker Compose file with Postgres service, optional PgAdmin, and production Leptos binary image |

## Workflow
1. **Detect subcommand** and target directory.
2. **Scan** — for `project`/`workspace`, this is the first scan and will initialize the cache.  For module additions, confirm the existing scan cache is fresh.
3. **Dialogue** — collect required parameters (project name, Postgres DB name, optional modules to include, etc.).
4. **Bootstrap Chain** (project/workspace only) — runs the full Project Bootstrap Chain:
   - `project-leptos-axum` or `project-leptos-workspace` (mandatory)
   - `docker-infrastructure` (if selected)
   - `module-auth` (if selected)
   - `module-background-jobs` (if selected)
   - `quality-gates` (always)
5. **Module addition** (module-* subcommands) — agent writes files, registers `pub mod` declarations, and adds any required Cargo.toml dependencies.
6. **Gate** — `quality-gates` runs the full suite.
7. **Present** — show generated file tree and next steps (e.g., `DATABASE_URL → sqlx migrate run → cargo leptos watch`).

## Examples
```
/rust-fullstack-agents:scaffold project my_app
```
Creates a complete `start-axum` project skeleton in `./my_app/` with `Cargo.toml`,
`Leptos.toml`, `src/main.rs`, `src/lib.rs`, `src/app.rs`, and `.env.example`.

```
/rust-fullstack-agents:scaffold workspace my_platform
```
Creates a Cargo workspace at `./my_platform/` with `app/`, `server/`, and `shared/` member
crates pre-wired with shared feature flags.

```
/rust-fullstack-agents:scaffold module-auth
```
Adds the auth module to the current project: `tower-sessions` DB store, `axum-login`
backend, `AuthUser` entity, and session middleware inserted into the Axum router.

```
/rust-fullstack-agents:scaffold module-jobs
```
Adds `apalis` worker infrastructure: job queue extractor, PostgreSQL job store migration,
and worker startup in `src/main.rs`.

```
/rust-fullstack-agents:scaffold docker
```
Writes `docker-compose.yml` with Postgres + PgAdmin services and a production image
definition for the Leptos binary.

## Auto-Chain
After every scaffold subcommand:
1. `review/patterns-compliance` — audits all `.rs` files written.
2. `/rust-fullstack-agents:gate` — full quality-gates suite.
3. Present next-steps only after gate passes.
