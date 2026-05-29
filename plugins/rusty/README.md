# rusty — Rust Fullstack Agents

Pattern-driven generation, review, debugging, and quality gates for
Rust+Leptos+Axum+SQLx applications. SSR-first, server-fn-first, single language.

## Stack

| Layer             | Technologies                                       |
|-------------------|----------------------------------------------------|
| Language          | Rust 1.94+                                         |
| UI / SSR          | Leptos 0.8 (cargo-leptos 0.3 build)                |
| Web framework     | Axum 0.8                                           |
| Database          | SQLx 0.9 + Postgres                                |
| Auth              | tower-sessions 0.15 + axum-login 0.18              |
| Background jobs   | apalis (Postgres backend, no Redis required)        |
| Infrastructure    | Docker + Postgres + optional Nginx                 |

## Quick Start

```
/rusty:status
/rusty:scaffold project my-app
/rusty:generate entity product
/rusty:gate
```

## Commands (9)

| Command    | Purpose                                                  |
|------------|----------------------------------------------------------|
| `status`   | Show workspace layout, versions, scan cache age          |
| `analyze`  | Codebase, architecture, dependencies, patterns           |
| `generate` | Entity, page, form, server-fn, migration, job, websocket |
| `scaffold` | Project, workspace, domain/auth/jobs modules             |
| `review`   | Quality, security, performance, patterns, hydration, correctness |
| `debug`    | Error diagnosis, logs, profiling, hydration mismatch     |
| `optimize` | Performance, queries, WASM bundle, cleanup, refactoring  |
| `validate` | Entity, server-fn arch, hydration boundary               |
| `gate`     | Non-skippable quality-gate suite before commit/PR        |

## Skill Domains (40)

**Meta/orchestration:** using-rusty, rust-codebase-scanning, quality-gates

**Cargo/workspace:** workspace-architecture, cargo-leptos-config

**Leptos (8):** leptos-component, leptos-data-loading, leptos-server-fn,
leptos-action-form, leptos-routing, leptos-error-handling, leptos-islands,
leptos-hydration-discipline

**Axum (3):** axum-handler, axum-middleware, axum-websocket

**SQLx 0.9 (6):** sqlx-query, sqlx-pool, sqlx-migrations, sqlx-types,
sqlx-offline, sqlx-errors

**Domain/shared (5):** rust-error-handling, dto-domain, auth-session,
background-jobs, data-table

**Workflow (2):** debug, batch-error-resolution

**Rust language core (11):** rust-ownership-borrowing, rust-lifetimes,
rust-iterators-closures, rust-smart-pointers, rust-concurrency,
rust-traits-generics, rust-pattern-matching, rust-panic-vs-result,
rust-testing, rust-collections, rust-unsafe

Each language-core skill is grounded in The Rust Programming Language (The Book)
and ships grep detectors for the bugs it covers. They back the `/rusty:review correctness`
agent and auto-trigger from the `prompt-scan` hook on matching language keywords.

## Philosophy

**Compounding engineering.** Every generation step produces code that feeds the
next. The chain is: migration -> DTO + repo -> server fn(s) -> page component ->
form component -> quality-gates.

**SSR-first.** `Resource::new` (SSR-streamed) is the default. `LocalResource`
and client-only fetches are permitted only where the data source is
browser-only. Hydration discipline is enforced by a dedicated skill and review
agent.

**Server-fn-first.** The cross-language HTTP boundary from the previous
FastAPI+Next.js stack collapses into `#[server]` functions. One language,
one type system, one error enum.

**Single language.** No Python helpers, no TypeScript API routes. Rust from
database query to DOM hydration.
