# agents.md

Reference for all 35 user-facing agents in `rust-fullstack-agents`, grouped by category.
See [commands.md](./commands.md) for command entry points and [skills.md](./skills.md) for
the skills each agent depends on.

---

## 7-Phase Agent Lifecycle

Every agent in this plugin executes the same 7-phase lifecycle.  Individual sections below
reference this lifecycle by phase number.

| Phase | Name | Description |
|---|---|---|
| 1 | DETECT | Identify user intent; map to routing table in `using-rust-fullstack-agents` |
| 2 | SCAN | Confirm `rust-codebase-scanning` has run this session; invoke if not |
| 3 | DIALOGUE | Ask the minimum questions required to define the artifact |
| 4 | INVOKE | Call primary skill(s) from the routing table before writing any code |
| 5 | EXECUTION | Write files, one discrete step per file; maintain progress ledger for multi-step chains |
| 6 | POST-CHAIN | Run `review/patterns-compliance` on all `.rs` files written; fix violations |
| 7 | GATE | Invoke `quality-gates` full suite; present results only after gate passes |

---

## Review Agents (5)

Invoked via [`/rust-fullstack-agents:review`](../plugins/rust-fullstack-agents/commands/review.md).
All review agents are read-only (Phases 1–4 only; Phase 5 is report, not generation).

| Agent | Description | Trigger | Key skill deps |
|---|---|---|---|
| `code-quality` | Idiomatic Rust audit: error propagation, no `unwrap` in lib paths, derive hygiene, unused imports | `/review quality` | `quality-gates` |
| `security` | Input validation, non-macro SQL, session fixation, secret exposure, CSRF on mutations | `/review security` | `quality-gates`, `auth-session` |
| `performance` | N+1 query detection, blocking calls in async, oversized WASM includes, unnecessary clones | `/review performance` | `quality-gates`, `sqlx-query` |
| `patterns-compliance` | Row/Dto separation, `AppError` returns, `query!` macros, FK indexes, encoding consistency | `/review patterns`, auto-fires post-generation | `quality-gates`, `dto-domain` |
| `hydration` | `use_context` outside islands, `#[server]` fn placement, `<Suspense>` on async reads, feature guards | `/review hydration`, `/validate hydration` | `leptos-hydration-discipline` |

---

## Generate Agents (11)

Invoked via [`/rust-fullstack-agents:generate`](../plugins/rust-fullstack-agents/commands/generate.md).
All generate agents run the full 7-phase lifecycle.

| Agent | Description | Trigger | Patterns enforced | Key skill deps |
|---|---|---|---|---|
| `sqlx-entity` | CRUD: migration + Row/Dto + repo + server fns | `/generate entity` | Row/Dto split, `query!` macros, `AppError` returns, FK indexes | `sqlx-query`, `sqlx-types`, `dto-domain` |
| `leptos-page` | Route + view component + `Resource` for SSR data loading | `/generate page` | `<Suspense>` on every `Resource`, no blocking reads | `leptos-component`, `leptos-data-loading`, `leptos-routing` |
| `leptos-data-table` | Full table-page tree: server fn + `Resource` + `Suspense` + sortable table | `/generate data-table` | Pagination via server fn, no client-side filtering of server data | `leptos-data-loading`, `leptos-component`, `data-table` |
| `leptos-form` | `<ActionForm>` + `ServerAction` + backing `#[server]` fn | `/generate form` | `ActionForm` not `create_action`, `AppError` propagation | `leptos-action-form`, `leptos-server-fn` |
| `server-fn` | Bare `#[server]` fn(s) with encoding + `AppError` + offline cache update | `/generate server-fn` | No `unwrap`, `FromServerFnError` on `AppError`, encoding matches project | `leptos-server-fn`, `rust-error-handling` |
| `axum-handler` | Plain Axum handler registered in router with correct extractors | `/generate axum-handler` | `Extension`/`State` not global statics, typed extractors | `axum-handler` |
| `migration` | Timestamped SQL migration (UP + DOWN) | `/generate migration` | Unique timestamp, UP is reversible, FK indexes included | `sqlx-migrations`, `sqlx-types` |
| `background-job` | Apalis job struct + worker registration + optional cron | `/generate job` | `#[derive(Job)]`, typed payload, error type registered | `background-jobs` |
| `websocket` | Axum WebSocket upgrade handler + message loop | `/generate websocket` | Typed message enum, explicit close handling | `axum-websocket` |
| `auth-scaffold` | `tower-sessions` + `axum-login` wiring: user store, session layer, login/logout | `/generate auth` | `MemoryStore` only in tests, `SessionManagerLayer` before router | `auth-session` |
| `docker-service` | New service block in `docker-compose.yml` with health check + volumes | `/generate docker-service` | Named volumes, health check with retry, no plaintext secrets | (none — YAML only) |

The `fullstack` subcommand is not a single agent; it chains all relevant generate agents
via `agents/_core/orchestration.md`.

---

## Analyze Agents (4)

Invoked via [`/rust-fullstack-agents:analyze`](../plugins/rust-fullstack-agents/commands/analyze.md).
Read-only; update the session scan cache where noted.

| Agent | Description | Trigger | Key skill deps |
|---|---|---|---|
| `codebase` | Workspace inventory: crate list, entity count, server-fn list, migration ledger, feature flags | `/analyze codebase` | `rust-codebase-scanning` |
| `architecture` | Layer DAG: domain → repo → server-fn → component; flags layer violations | `/analyze architecture` | `rust-codebase-scanning`, `dto-domain` |
| `dependencies` | Cargo dependency audit: versions, duplicates, unused features, missing SQLx features | `/analyze dependencies` | `workspace-architecture`, `cargo-leptos-config` |
| `patterns` | Pattern coverage: which entities meet all architectural rules | `/analyze patterns` | `quality-gates`, `dto-domain` |

---

## Scaffold Agents (6)

Invoked via [`/rust-fullstack-agents:scaffold`](../plugins/rust-fullstack-agents/commands/scaffold.md).
All scaffold agents run the full 7-phase lifecycle.

| Agent | Description | Trigger | Patterns enforced | Key skill deps |
|---|---|---|---|---|
| `project-leptos-axum` | Single-crate `start-axum` project skeleton | `/scaffold project` | `Leptos.toml` present, `ssr`/`hydrate` features split, `DATABASE_URL` in `.env` | `workspace-architecture`, `cargo-leptos-config` |
| `project-leptos-workspace` | Multi-crate Cargo workspace | `/scaffold workspace` | Workspace resolver `= "2"`, shared feature flags | `workspace-architecture` |
| `module-domain` | Domain module: Row + Dto + repo skeleton + error variant | `/scaffold module-domain` | Row/Dto separation from day one | `dto-domain`, `rust-error-handling` |
| `module-auth` | Auth module: `tower-sessions` + `axum-login` + DB user store | `/scaffold module-auth` | `MemoryStore` never in production, `AuthUser` implements `axum_login::AuthUser` | `auth-session` |
| `module-background-jobs` | `apalis` worker setup + job table migration + cron skeleton | `/scaffold module-jobs` | Job payload is `Serialize`/`Deserialize`, worker registered in `main.rs` | `background-jobs` |
| `docker-infrastructure` | Docker Compose: Postgres + optional PgAdmin + Leptos binary image | `/scaffold docker` | Health checks, named volumes, `.env` secrets via `env_file` | (none — YAML only) |

---

## Debug Agents (4)

Invoked via [`/rust-fullstack-agents:debug`](../plugins/rust-fullstack-agents/commands/debug.md).
REPRODUCE → INVESTIGATE before any fix.

| Agent | Description | Trigger | Key skill deps |
|---|---|---|---|
| `error-diagnosis` | Runtime panic / logic error: reproduce, stack trace, root cause, targeted fix | `/debug error` | `debug` |
| `log-analysis` | Parse logs for error patterns, timing spikes, repeated failures | `/debug logs` | `debug` |
| `performance-profiling` | Profile async tasks, find N+1, measure WASM bundle contribution | `/debug performance` | `debug`, `sqlx-query` |
| `hydration-mismatch` | SSR/hydration diff, `use_context` placement, feature guard issues | `/debug hydration` | `leptos-hydration-discipline`, `debug` |

---

## Optimize Agents (5)

Invoked via [`/rust-fullstack-agents:optimize`](../plugins/rust-fullstack-agents/commands/optimize.md).
Document baseline → propose change → gate.

| Agent | Description | Trigger | Key skill deps |
|---|---|---|---|
| `performance` | Async throughput: blocking-in-async, pool tuning, server-fn latency | `/optimize performance` | `quality-gates`, `axum-handler` |
| `query-optimization` | N+1 rewrites, missing indexes, CTE conversions, `RETURNING` usage | `/optimize queries` | `sqlx-query`, `sqlx-errors` |
| `wasm-bundle` | Heavy-dep audit, island conversion, unused hydrate features | `/optimize wasm` | `leptos-islands`, `cargo-leptos-config` |
| `code-cleanup` | Dead code, redundant clones, `Arc<Mutex<>>` nesting, format drift | `/optimize cleanup` | `quality-gates` |
| `refactoring` | Extract patterns, consolidate errors, improve module boundaries | `/optimize refactor` | `dto-domain`, `rust-error-handling` |
