# skills.md

All 29 skills in `rusty`, grouped by domain.  See [agents.md](./agents.md)
for which agents depend on each skill and [commands.md](./commands.md) for how commands
trigger them.

---

## Meta / Orchestration (3)

### `using-rusty`
**Purpose:** Hard routing gate — maps every user intent to the correct skill(s) and agent(s)
before any code is written.  
**Auto-trigger:** Every message involving Rust, Leptos, Axum, or SQLx code.  
**Key patterns:** 4-step hard gate (DETECT → MATCH → INVOKE → SCAN); rationalization prevention table.  
**Anti-patterns prevented:** Writing code before invoking skills; "it's a small change" bypass; post-hoc skill invocation.

### `quality-gates`
**Purpose:** Defines the 10-step quality-gate suite and its pass/fail criteria.  
**Auto-trigger:** Invoked by `/rusty:gate`; also fires as Phase 7 of every generate/scaffold/optimize agent.  
**Key patterns:** fmt → clippy(ssr) → clippy(hydrate) → check → sqlx prepare --check → migration lint → hydration lint → patterns review → audit → summary.  
**Anti-patterns prevented:** Skipping gate for "quick fixes"; declaring done without gate; `RUSTFA_FULL_GATE` bypass when not in CI.

### `rust-codebase-scanning`
**Purpose:** Scans the project's actual style conventions and writes a session cache that
overrides skill defaults for all downstream generation.  
**Auto-trigger:** Phase 2 (SCAN) of every agent; explicitly via `/rusty:analyze scanning`.  
**Key patterns:** Reads `Cargo.toml`, existing entities, server-fn encoding in use, error type name, audit-field conventions, FK naming.  
**Anti-patterns prevented:** Generating code that contradicts established project style; stale cache drift after structural changes.  
**Official-docs reference:** [Cargo workspaces](https://doc.rust-lang.org/cargo/reference/workspaces.html).

---

## Workspace + Cargo (3)

### `workspace-architecture`
**Purpose:** Enforces correct Cargo workspace layout: resolver `"2"`, shared feature flags,
crate boundary conventions.  
**Auto-trigger:** `scaffold project`, `scaffold workspace`, `analyze dependencies`.  
**Key patterns:** `workspace.resolver = "2"`; no circular crate deps; `app` crate feature-gated on `ssr`/`hydrate`; shared types in a `shared` crate.  
**Anti-patterns prevented:** Resolver `"1"` with feature unification bugs; duplicating types across crates.  
**Official-docs references:** [Cargo workspaces](https://doc.rust-lang.org/cargo/reference/workspaces.html), [features](https://doc.rust-lang.org/cargo/reference/features.html), [resolver](https://doc.rust-lang.org/cargo/reference/resolver.html).

### `cargo-leptos-config`
**Purpose:** Encodes `Leptos.toml` and `cargo-leptos` invocation patterns.  
**Auto-trigger:** `scaffold project`, `analyze dependencies`, `optimize wasm`.  
**Key patterns:** `site-root`, `output-name`, `end-to-end-test-dir`; `cargo leptos watch` for dev, `cargo leptos build --release` for production.  
**Anti-patterns prevented:** Missing `Leptos.toml`; incorrect binary name in Docker; `cargo build` instead of `cargo leptos build`.  
**Official-docs reference:** [cargo-leptos README](https://github.com/leptos-rs/cargo-leptos).

### `sqlx-offline`
**Purpose:** Governs `cargo sqlx prepare` and the `.sqlx/` offline cache.  
**Auto-trigger:** After every generation that adds a `query!` macro; Step 5 of `quality-gates`.  
**Key patterns:** `.sqlx/` must be committed; `SQLX_OFFLINE=true` in CI; `cargo sqlx prepare` run after every new or changed query.  
**Anti-patterns prevented:** Stale cache causing CI failures; missing `SQLX_OFFLINE=true`; checking in generated code without re-running prepare.  
**Official-docs reference:** [sqlx docs.rs](https://docs.rs/sqlx/latest/sqlx/).

---

## Leptos (7)

### `leptos-component`
**Purpose:** Patterns for `#[component]` AND `#[island]` functions plus reactivity primitives (`RwSignal`, `Memo`, `Effect`, signal splitting). Includes guidance on when to use a plain helper function instead of either attribute.  
**Auto-trigger:** Any generation of a `.rs` file containing a Leptos component, island, or reactive primitive.  
**Key patterns:** Props derive `#[prop(optional)]` for optional fields; `Children` not `ChildrenFn` unless closure needed; interactive functions are `#[island]`, server-only static ones are `#[component]`, reusable interactive helpers called from inside an island are plain `fn -> impl IntoView`.  
**Anti-patterns prevented:** Interactive markup (`on:`/signal/Effect/ServerAction) declared as `#[component]`; over-componentizing into sibling `#[island]`s that share signals via props (fragmented ownership); `#[component]` returning `HtmlElement` directly.  
**Official-docs references:** [Leptos book ch. 3](https://book.leptos.dev/), [ch. 6.1–6.4](https://book.leptos.dev/).

### `leptos-data-loading`
**Purpose:** `Resource`, `AsyncDerived`, `Memo`, and `<Suspense>` patterns for SSR data.  
**Auto-trigger:** Any generation of a page or component that loads data.  
**Key patterns:** `Resource::new` for server data; `<Suspense fallback=...>` wraps every async read; no blocking resources in SSR paths without `<Transition>`.  
**Anti-patterns prevented:** `create_resource` called without `<Suspense>`; data fetched in component body synchronously.  
**Official-docs references:** [Leptos book ch. 14.1, 14.3, 14.4](https://book.leptos.dev/).

### `leptos-server-fn`
**Purpose:** `#[server]` fn definition, encoding selection, `FromServerFnError` wiring.  
**Auto-trigger:** Every `generate server-fn`, `generate form`, `generate entity`.  
**Key patterns:** `#[server(endpoint = "...", encoding = "PostUrl")]`; args must be `Serialize`/`Deserialize`; return `Result<T, AppError>`; `FromServerFnError` implemented on `AppError`.  
**Anti-patterns prevented:** `Result<T, String>` return; non-serializable args; hardcoded `/api/` prefixes that conflict with Axum routes.  
**Official-docs references:** [Leptos book ch. 15.1–15.3](https://book.leptos.dev/).

### `leptos-action-form`
**Purpose:** `<ActionForm>` and `ServerAction` wiring for mutation forms. Forms are `#[island]` — the form, its trigger (if modal-opened), and its action buttons share one ownership tree.  
**Auto-trigger:** `generate form`, `generate entity` (form step).  
**Key patterns:** `let action = ServerAction::<MyFn>::new()`; `<ActionForm action=action>`; pending/error state derived from `action.pending()` and `action.value()`; form function declared `#[island]`.  
**Anti-patterns prevented:** Form declared as `#[component]` (dead handlers, no `.pending()` reactivity); trigger in one `#[island]` and form in another (fragmented ownership); `create_action` for form submission (use `ServerAction`); ignoring `action.value()` error state.  
**Official-docs reference:** [Leptos book ch. 16.1](https://book.leptos.dev/).

### `leptos-routing`
**Purpose:** `<Router>`, `<Route>`, and nested route patterns.  
**Auto-trigger:** `generate page`, `generate fullstack` (route registration step).  
**Key patterns:** Routes registered in `src/app.rs`; `<Route path="..." view=PageComponent />`; dynamic segments use `use_params`.  
**Anti-patterns prevented:** Routes defined in component bodies; missing `<Outlet>` for nested routes.  
**Official-docs reference:** [Leptos book ch. 6.1–6.4](https://book.leptos.dev/).

### `leptos-error-handling`
**Purpose:** `ErrorBoundary`, `AppError` display in UI, `<Suspense>` error slots.  
**Auto-trigger:** Any generation involving `Result` display in a component.  
**Key patterns:** `<ErrorBoundary fallback=|errors| view!{ ... }>` wraps fallible resources; `AppError` implements `Display` for human-readable messages.  
**Anti-patterns prevented:** Panicking on error in view; `unwrap()` inside `view!` macro.  
**Official-docs reference:** [Leptos book ch. 18](https://book.leptos.dev/).

### `leptos-hydration-discipline`
**Purpose:** SSR/hydration safety rules — the 13 canonical anti-patterns with grep detectors. Includes the islands-mode dead-UI detector (interactive markup inside `#[component]`).  
**Auto-trigger:** `review hydration`, `debug hydration`, `validate hydration`, Phase 7 hydration lint of `quality-gates`.  
**Key patterns:** Interactive primitives only inside `#[island]`; `#[cfg(feature = "hydrate")]` on all browser API calls; `<Suspense>` on every `Resource`; `Resource::new` (not `LocalResource`) for primary page data; `<Portal>` mounted from inside an island.  
**Anti-patterns prevented:** `on:`/`RwSignal`/`Effect`/`ServerAction` inside `#[component]` (Forbidden 13, dominant dead-UI bug); hydration mismatch panics; missing `<Suspense>`; `RwSignal` derived state.  
**Official-docs references:** [Leptos book ch. 14.4](https://book.leptos.dev/), [leptos-use SSR](https://leptos-use.rs/server_side_rendering.html).

### `leptos-islands`
**Purpose:** Enterprise SSR Islands architecture. Teaches the four boundaries — hydration vs component vs ownership vs code-organization — and the rule that hydration boundaries follow ownership boundaries, not file/component boundaries. Covers modal/sheet/drawer/portal ownership, interactive helper functions vs sibling islands, and `RwSignal` cross-island incompatibility.  
**Auto-trigger:** Adding `#[island]`/`#[component]`, designing hydration boundaries, building modals/sheets/dialogs/forms, debugging dead buttons or dead inputs, configuring `leptos/islands`, sizing WASM, `optimize wasm`, any generation in a project using island architecture.  
**Key patterns:** SSR-first by default; one `#[island]` per independent ownership tree (NOT per reusable interactive helper); reusable interactive helpers are plain `fn -> impl IntoView`; trigger + modal state + content + form + action buttons live in one island subtree; portals mounted from inside islands; islands-aware router for in-app navigation.  
**Anti-patterns prevented:** Whole-page mega-island (React-style full hydration); fragmenting one ownership tree across sibling `#[island]`s that share signals via props; `RwSignal` passed across island boundaries; `<Portal>` mounted from `#[component]` (modal interactivity dies); `Island`-suffixed names on non-hydration helpers; static UI marked `#[island]` (wasted WASM); interactive UI marked `#[component]` (dead handlers).  
**Official-docs reference:** [Leptos book ch. 18 Islands](https://book.leptos.dev/islands/), [0.8 islands-router](https://leptos.dev/blog/islands-in-leptos-08/).

---

## Axum (3)

### `axum-handler`
**Purpose:** Axum handler patterns: extractors, state injection, response types.  
**Auto-trigger:** `generate axum-handler`, `optimize performance`.  
**Key patterns:** `State(pool): State<PgPool>` extractor; typed `Json<T>` responses; `axum::response::IntoResponse` for custom types; no global statics.  
**Anti-patterns prevented:** `Extension` for the DB pool (use `State`); `unwrap()` on extractor failures; blocking operations in handler body.  
**Official-docs reference:** [axum docs.rs](https://docs.rs/axum/latest/axum/).

### `axum-middleware`
**Purpose:** Tower middleware integration, layer ordering, `axum::middleware::from_fn`.  
**Auto-trigger:** `scaffold module-auth`, `generate auth`.  
**Key patterns:** `ServiceBuilder` for middleware stacks; `SessionManagerLayer` before `AuthManagerLayer`; `from_fn_with_state` for stateful middleware.  
**Anti-patterns prevented:** Wrong layer order causing session/auth misses; middleware added after `Router::new()` that should be before.  
**Official-docs references:** [axum CHANGELOG 0.7→0.8](https://github.com/tokio-rs/axum/blob/main/axum/CHANGELOG.md), [tower-sessions](https://docs.rs/tower-sessions/latest/tower_sessions/).

### `axum-websocket`
**Purpose:** Axum WebSocket upgrade, `WebSocketUpgrade`, message loop, close handling.  
**Auto-trigger:** `generate websocket`.  
**Key patterns:** `ws.on_upgrade(|socket| async move { ... })`; explicit `Message::Close` handling; typed message enum; `split()` for concurrent send/receive.  
**Anti-patterns prevented:** Holding upgrade across await points; missing close frame handling; `String` messages without typed wrapper.  
**Official-docs reference:** [axum docs.rs `extract::ws`](https://docs.rs/axum/latest/axum/).

---

## SQLx (6)

### `sqlx-query`
**Purpose:** `query!`, `query_as!`, `query_scalar!` macro patterns and parameter binding.  
**Auto-trigger:** Every generation that writes a SQL query.  
**Key patterns:** Always use typed macros (`query!`, `query_as!`) not raw string queries; bind parameters with `$1`, `$2`; use `fetch_all`, `fetch_one`, `fetch_optional` appropriately.  
**Anti-patterns prevented:** Raw `sqlx::query` string interpolation (SQL injection vector); `fetch_one` when zero rows is valid.  
**Official-docs reference:** [sqlx docs.rs](https://docs.rs/sqlx/latest/sqlx/).

### `sqlx-pool`
**Purpose:** `PgPool` setup, connection limits, timeout configuration, `State` injection.  
**Auto-trigger:** `scaffold project`, `generate entity` (repo step).  
**Key patterns:** `PgPoolOptions::new().max_connections(N).connect(&url)`; pool passed via Axum `State`, not global; `acquire()` timeout set.  
**Anti-patterns prevented:** New connection per request; `unwrap()` on pool acquire; hardcoded `max_connections` without environment variable.  
**Official-docs reference:** [sqlx docs.rs](https://docs.rs/sqlx/latest/sqlx/).

### `sqlx-migrations`
**Purpose:** Migration file conventions, `sqlx::migrate!`, timestamp format.  
**Auto-trigger:** `generate migration`, `validate`, `quality-gates` migration lint.  
**Key patterns:** Files named `<YYYYMMDDHHMMSS>_<description>.sql`; always include a DOWN block; `sqlx::migrate!()` in `main.rs` startup.  
**Anti-patterns prevented:** Duplicate timestamps; missing DOWN block; editing applied migrations.  
**Official-docs reference:** [sqlx docs.rs](https://docs.rs/sqlx/latest/sqlx/), [sqlx CHANGELOG 0.8→0.9](https://raw.githubusercontent.com/launchbadge/sqlx/main/CHANGELOG.md).

### `sqlx-types`
**Purpose:** SQL-to-Rust type mapping: all type pairs from the orchestration type table.  
**Auto-trigger:** `generate entity`, `generate migration`, `analyze dependencies` (feature check).  
**Key patterns:** `uuid::Uuid` requires `sqlx/uuid` feature; `chrono::DateTime<Utc>` requires `sqlx/chrono`; `rust_decimal::Decimal` requires `sqlx/rust_decimal`; `Json<T>` requires `sqlx/json`.  
**Anti-patterns prevented:** Using `String` for UUID columns; missing SQLx feature flags; nullable column not wrapped in `Option<T>`.  
**Official-docs reference:** [sqlx docs.rs](https://docs.rs/sqlx/latest/sqlx/).

### `sqlx-errors`
**Purpose:** Mapping `sqlx::Error` to `AppError` variants; SQLSTATE code handling.  
**Auto-trigger:** Every `generate entity` (repo step), `optimize queries`.  
**Key patterns:** `sqlx::Error::RowNotFound` → `AppError::NotFound`; `sqlx::Error::Database` SQLSTATE 23505 → `AppError::Conflict`; never expose raw `sqlx::Error` across the server-fn boundary.  
**Anti-patterns prevented:** Leaking `sqlx::Error` to the client; `unwrap()` on query results; not handling unique-constraint violations specifically.  
**Official-docs references:** [sqlx docs.rs](https://docs.rs/sqlx/latest/sqlx/), [thiserror](https://docs.rs/thiserror/latest/thiserror/).

### `sqlx-pool` *(see above)*

---

## Domain (3)

### `dto-domain`
**Purpose:** Row/Dto separation: `Row` struct (sqlx-facing), `Dto` struct (wire-facing).  
**Auto-trigger:** `generate entity`, `scaffold module-domain`, `validate <entity>`.  
**Key patterns:** `<Name>Row` derives `sqlx::FromRow`; `<Name>Dto` derives `Serialize`/`Deserialize`; conversion via `From<Row> for Dto`; no SQLx derives on Dto.  
**Anti-patterns prevented:** Single struct with both `sqlx::FromRow` and `Serialize` on wire; DB column names leaking to API consumers.

### `rust-error-handling`
**Purpose:** `AppError` enum definition, `thiserror` usage, `anyhow` vs explicit error types.  
**Auto-trigger:** Every generation that introduces a new error path.  
**Key patterns:** `#[derive(thiserror::Error)]` on `AppError`; `anyhow` only in bin targets; `?` propagation throughout; no `unwrap()`/`expect()` outside tests.  
**Anti-patterns prevented:** `Box<dyn Error>` in server fns; `anyhow::Error` crossing the server-fn boundary; `expect("this can't happen")` in production code.  
**Official-docs references:** [thiserror](https://docs.rs/thiserror/latest/thiserror/), [anyhow](https://docs.rs/anyhow/latest/anyhow/).

### `auth-session`
**Purpose:** `tower-sessions` session store, `axum-login` `AuthUser` trait, login/logout patterns.  
**Auto-trigger:** `generate auth`, `scaffold module-auth`.  
**Key patterns:** `SessionManagerLayer` before `AuthManagerLayer`; `MemoryStore` in tests only; `AuthUser` `id()` returns a stable user identifier; logout calls `session.flush()`.  
**Anti-patterns prevented:** Session token in URL; `MemoryStore` in production; login without session regeneration.  
**Official-docs references:** [tower-sessions](https://docs.rs/tower-sessions/latest/tower_sessions/), [axum-login](https://docs.rs/axum-login/latest/axum_login/).

---

## Workflow (4)

### `background-jobs`
**Purpose:** Apalis job definition, worker registration, PostgreSQL job store, cron schedule.  
**Auto-trigger:** `generate job`, `scaffold module-jobs`.  
**Key patterns:** `#[derive(Job, Serialize, Deserialize)]` on job struct; worker registered in `main.rs`; `apalis_sql::PostgresStorage` for persistence; cron via `apalis::cron::CronWorker`.  
**Anti-patterns prevented:** In-memory job store in production; job payload not serializable; cron worker not started before `serve()`.

### `data-table`
**Purpose:** Leptos data-table pattern: server-side pagination/sort/filter, `Resource`, column spec.  
**Auto-trigger:** `generate data-table`.  
**Key patterns:** All filtering/sorting via server fn parameters; `Resource` re-fetches on param signal change; `<Suspense>` wraps table; column spec struct drives both header and cell rendering.  
**Anti-patterns prevented:** Client-side filtering of full dataset; missing loading skeleton; sort state held in non-signal variable.

### `debug`
**Purpose:** Root-cause-first debugging discipline: REPRODUCE → INVESTIGATE → HYPOTHESIZE → FIX.  
**Auto-trigger:** Every `debug` subcommand.  
**Key patterns:** Never propose a fix before confirming reproduction; state hypothesis with file+line evidence; minimal targeted fix; re-run gate after source changes.  
**Anti-patterns prevented:** Guessing fixes; rewriting unrelated code to "make it cleaner" during debug; declaring done without verifying the error no longer appears.

### `batch-error-resolution`
**Purpose:** Multi-error triage: group `rustc` errors by root cause, fix in dependency order.  
**Auto-trigger:** `debug compile`, `debug batch`.  
**Key patterns:** Parse all errors before proposing fixes; group by root cause (not by file); fix upstream errors first to avoid fix-loop thrash; re-run `cargo check` after each group.  
**Anti-patterns prevented:** Fixing errors in file order (causes thrash); proposing fixes for downstream errors caused by an upstream error not yet fixed.
