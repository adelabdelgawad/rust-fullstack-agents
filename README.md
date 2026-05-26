# fullstack-agents

Claude Code plugin for Rust+Leptos+Axum+SQLx fullstack development. Pattern-driven
generation, review, scaffolding, debugging, and non-skippable quality gates.

## Stack

| Layer             | Technologies                                       |
|-------------------|----------------------------------------------------|
| Language          | Rust 1.94+                                         |
| UI / SSR          | Leptos 0.8 (cargo-leptos build)                    |
| Web framework     | Axum 0.8                                           |
| Database          | SQLx 0.9 + Postgres                                |
| Auth              | tower-sessions + axum-login                        |
| Background jobs   | apalis (Postgres backend)                          |
| Infrastructure    | Docker + Postgres + optional Nginx                 |

## Installation

### From the marketplace

```
/plugin marketplace add rust-fullstack-agents
/plugin install rust-fullstack-agents
```

### From local clone

```bash
git clone https://github.com/adelabdelgawad/fullstack-agents
cd fullstack-agents
bash install.sh /path/to/your/project
```

Then in Claude Code:

```
/rust-fullstack-agents:status
```

## Commands (9)

| Command    | Usage                                                      |
|------------|------------------------------------------------------------|
| `analyze`  | `/rust-fullstack-agents:analyze [codebase|architecture|dependencies|patterns]` |
| `generate` | `/rust-fullstack-agents:generate [entity|page|form|server-fn|migration|job|...] <name>` |
| `scaffold` | `/rust-fullstack-agents:scaffold [project|workspace|module-domain|...] <name>` |
| `review`   | `/rust-fullstack-agents:review [quality|security|performance|patterns|hydration]` |
| `debug`    | `/rust-fullstack-agents:debug [error|compile|logs|performance|hydration|batch]` |
| `optimize` | `/rust-fullstack-agents:optimize [performance|queries|wasm|cleanup|refactor]` |
| `validate` | `/rust-fullstack-agents:validate [entity|server-fn-arch|hydration|quality-gates]` |
| `gate`     | `/rust-fullstack-agents:gate` — runs full quality-gate suite |
| `status`   | `/rust-fullstack-agents:status` — workspace detection summary |

## Skill Domains (29)

**Meta/orchestration (3):** using-rust-fullstack-agents, rust-codebase-scanning,
quality-gates

**Cargo/workspace (2):** workspace-architecture, cargo-leptos-config

**Leptos (8):** leptos-component, leptos-data-loading, leptos-server-fn,
leptos-action-form, leptos-routing, leptos-error-handling, leptos-islands,
leptos-hydration-discipline

**Axum (3):** axum-handler, axum-middleware, axum-websocket

**SQLx 0.9 (6):** sqlx-query, sqlx-pool, sqlx-migrations, sqlx-types,
sqlx-offline, sqlx-errors

**Domain/shared (5):** rust-error-handling, dto-domain, auth-session,
background-jobs, data-table

**Workflow/discipline (2):** debug, batch-error-resolution

## Agents (35)

| Group     | Count | Agents                                                                    |
|-----------|-------|---------------------------------------------------------------------------|
| review    | 5     | code-quality, security, performance, patterns-compliance, hydration       |
| generate  | 11    | sqlx-entity, leptos-page, leptos-data-table, leptos-form, server-fn, axum-handler, migration, background-job, websocket, auth-scaffold, docker-service |
| analyze   | 4     | codebase, architecture, dependencies, patterns                            |
| scaffold  | 6     | project-leptos-axum, project-leptos-workspace, module-domain, module-auth, module-background-jobs, docker-infrastructure |
| debug     | 4     | error-diagnosis, log-analysis, performance-profiling, hydration-mismatch  |
| optimize  | 5     | performance, query-optimization, wasm-bundle, code-cleanup, refactoring   |

## Typical Workflow

```
# 1. Start
/rust-fullstack-agents:status

# 2. Scaffold a new project (or open an existing one)
/rust-fullstack-agents:scaffold project my-app

# 3. Generate a domain entity with full CRUD
/rust-fullstack-agents:generate entity product

# 4. Review before committing
/rust-fullstack-agents:review quality

# 5. Gate (mandatory before PR)
/rust-fullstack-agents:gate
```

## Philosophy

SSR-first, server-fn-first, single language. The cross-language boundary from
FastAPI+Next.js collapses into `#[server]` functions. One codebase, one type
system, one error enum. Quality gates are non-skippable.

## License

MIT
