# LEPTOS_OFFICIAL_DOCS_REFERENCE

Maps every primary-source documentation page and changelog item to the skill or agent
that encodes the fact.  Use this table when verifying that a skill's rules are grounded in
official documentation.  Each row: source URL → skill / agent → fact encoded.

---

## Leptos Book — https://book.leptos.dev/

| Chapter / Section | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| Chapter 3 — Components and Props | https://book.leptos.dev/ | `leptos-component` | `#[component]` signature rules; `#[prop(optional)]` for optional props; `Children` type for slot children |
| Chapter 6.1 — Router Setup | https://book.leptos.dev/ | `leptos-routing` | `<Router>` wraps the entire app; routes declared with `<Route path="..." view=.../>` |
| Chapter 6.2 — Nested Routing | https://book.leptos.dev/ | `leptos-routing` | `<Outlet/>` required in parent view for nested routes; missing `<Outlet>` causes blank child pages |
| Chapter 6.3 — Params and Queries | https://book.leptos.dev/ | `leptos-routing` | `use_params` for dynamic path segments; `use_query` for query strings; both return reactive signals |
| Chapter 6.4 — Navigation | https://book.leptos.dev/ | `leptos-routing` | `<A href="...">` for client-side navigation; `use_navigate()` for programmatic navigation |
| Chapter 14.1 — Async Data with Resources | https://book.leptos.dev/ | `leptos-data-loading` | `Resource::new(source_signal, fetcher)` for SSR-aware async data; fetcher is a `#[server]` fn call |
| Chapter 14.3 — `<Suspense>` | https://book.leptos.dev/ | `leptos-data-loading` | Every `Resource` read must be inside a `<Suspense fallback=...>` component; missing `<Suspense>` panics on server |
| Chapter 14.4 — Streaming and Transition | https://book.leptos.dev/ | `leptos-data-loading`, `leptos-hydration-discipline` | `<Transition>` keeps showing stale data while new data loads; `<Suspense>` shows fallback; use `Transition` for pagination |
| Chapter 15.1 — Server Functions Intro | https://book.leptos.dev/ | `leptos-server-fn` | `#[server]` attribute compiles differently on server vs client; server fn body runs only on server |
| Chapter 15.2 — Server Function Arguments | https://book.leptos.dev/ | `leptos-server-fn` | All args must implement `Serialize + Deserialize`; encoding determines how args are transmitted |
| Chapter 15.3 — Server Function Return Types | https://book.leptos.dev/ | `leptos-server-fn`, `leptos-error-handling` | Return type must be `Result<T, E>` where `E: Error + Serialize + FromServerFnError`; `AppError` must implement `FromServerFnError` |
| Chapter 16.1 — `<ActionForm>` | https://book.leptos.dev/ | `leptos-action-form` | `ServerAction::<MyFn>::new()` creates a typed action; `<ActionForm action=action>` wires submission; `action.value()` holds the `Result` |
| Chapter 18 — Islands Architecture | https://book.leptos.dev/ | `leptos-islands` | `#[island]` marks interactive components; non-island server components render to static HTML; WASM bundle only loads island code |

---

## cargo-leptos — https://github.com/leptos-rs/cargo-leptos

| Item | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| `Leptos.toml` required fields | https://github.com/leptos-rs/cargo-leptos | `cargo-leptos-config` | `site-root`, `output-name`, `bin-package`, `lib-package` are mandatory in `Leptos.toml` |
| `cargo leptos watch` | https://github.com/leptos-rs/cargo-leptos | `cargo-leptos-config` | Dev server with hot reload; do not use `cargo run` for Leptos projects |
| `cargo leptos build --release` | https://github.com/leptos-rs/cargo-leptos | `cargo-leptos-config` | Production build command; outputs binary + WASM + assets under `site-root` |
| `--features ssr` vs `--features hydrate` | https://github.com/leptos-rs/cargo-leptos | `cargo-leptos-config`, `quality-gates` | clippy must be run with both features separately; code guarded by `#[cfg(feature = "ssr")]` is not checked by default |
| `WASM_BINDGEN_TARGET` | https://github.com/leptos-rs/cargo-leptos | `leptos-islands` | Must be `web` for browser target; `bundler` target requires additional wasm-pack config |

---

## Axum — https://docs.rs/axum/latest/axum/

| Item | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| `State` extractor | https://docs.rs/axum/latest/axum/ | `axum-handler` | `State(pool): State<PgPool>` is the correct pattern; `Extension` is legacy and should not be used for new code |
| `Router::with_state` | https://docs.rs/axum/latest/axum/ | `axum-handler` | State must be provided via `Router::with_state(state)`, not `Router::layer(Extension(...))` |
| `axum::extract::ws::WebSocketUpgrade` | https://docs.rs/axum/latest/axum/ | `axum-websocket` | Upgrade handler receives `WebSocketUpgrade`; call `.on_upgrade(|socket| async {...})` |
| `axum::middleware::from_fn_with_state` | https://docs.rs/axum/latest/axum/ | `axum-middleware` | Use `from_fn_with_state` when middleware needs access to app state |
| `IntoResponse` | https://docs.rs/axum/latest/axum/ | `axum-handler` | Custom response types implement `IntoResponse`; do not return `String` directly from handlers |
| `Router::nest` | https://docs.rs/axum/latest/axum/ | `axum-handler` | Nest sub-routers for module-level route grouping |

---

## Axum CHANGELOG 0.7 → 0.8 — https://github.com/tokio-rs/axum/blob/main/axum/CHANGELOG.md

| Change | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| `Extension` extractor deprecated for state | https://github.com/tokio-rs/axum/blob/main/axum/CHANGELOG.md | `axum-handler`, `axum-middleware` | `Extension` removed from recommended patterns in 0.7; `State` is the 0.8 standard |
| Middleware function signature change | https://github.com/tokio-rs/axum/blob/main/axum/CHANGELOG.md | `axum-middleware` | Middleware functions in 0.8 use `Next` (not `Next<B>`); generic body parameter removed |
| `axum::extract::MatchedPath` | https://github.com/tokio-rs/axum/blob/main/axum/CHANGELOG.md | `axum-handler` | Available as extractor in 0.8 for route-matched path string |
| `Router::fallback` signature | https://github.com/tokio-rs/axum/blob/main/axum/CHANGELOG.md | `axum-handler` | `fallback` now accepts a handler directly without wrapping in `get()` |

---

## SQLx — https://docs.rs/sqlx/latest/sqlx/

| Item | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| `query!` macro type checking | https://docs.rs/sqlx/latest/sqlx/ | `sqlx-query` | `query!` verifies SQL at compile time against the live DB (or `.sqlx/` cache); raw `query` does not |
| `query_as!` | https://docs.rs/sqlx/latest/sqlx/ | `sqlx-query` | Maps result rows to a struct; struct must match column names or use `AS` aliases |
| `sqlx::FromRow` derive | https://docs.rs/sqlx/latest/sqlx/ | `dto-domain`, `sqlx-query` | Applied to `Row` structs only; not to `Dto` structs used on the wire |
| `PgPoolOptions` | https://docs.rs/sqlx/latest/sqlx/ | `sqlx-pool` | `max_connections`, `acquire_timeout`, `idle_timeout` configured via builder; `connect_lazy` for optional startup |
| `sqlx::migrate!()` | https://docs.rs/sqlx/latest/sqlx/ | `sqlx-migrations` | Embeds migration SQL at compile time; run via `.run(&pool).await` at startup |
| `fetch_one` vs `fetch_optional` | https://docs.rs/sqlx/latest/sqlx/ | `sqlx-query` | `fetch_one` returns error if no row; `fetch_optional` returns `Option<T>`; use `fetch_optional` for lookups |
| `SQLX_OFFLINE=true` | https://docs.rs/sqlx/latest/sqlx/ | `sqlx-offline` | Required for CI builds without a live DB; requires up-to-date `.sqlx/` cache |
| `sqlx::types::Json<T>` | https://docs.rs/sqlx/latest/sqlx/ | `sqlx-types` | Wraps typed JSONB values; requires `sqlx/json` feature flag |
| `sqlx::types::Uuid` | https://docs.rs/sqlx/latest/sqlx/ | `sqlx-types` | Requires `sqlx/uuid` feature; maps Postgres `UUID` to `uuid::Uuid` |
| `sqlx::types::Decimal` | https://docs.rs/sqlx/latest/sqlx/ | `sqlx-types` | Requires `sqlx/rust_decimal` feature; maps Postgres `NUMERIC` to `rust_decimal::Decimal` |

---

## SQLx CHANGELOG 0.8 → 0.9 — https://raw.githubusercontent.com/launchbadge/sqlx/main/CHANGELOG.md

| Change | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| `query!` offline cache format change | https://raw.githubusercontent.com/launchbadge/sqlx/main/CHANGELOG.md | `sqlx-offline` | 0.9 changed `.sqlx/` JSON schema; caches from 0.8 must be regenerated after upgrade |
| `PgConnectOptions` TLS defaults | https://raw.githubusercontent.com/launchbadge/sqlx/main/CHANGELOG.md | `sqlx-pool` | TLS verify-mode changed in 0.9; `sslmode=require` behavior differs from 0.8; explicit `sslmode` in `DATABASE_URL` recommended |
| `chrono` feature renamed | https://raw.githubusercontent.com/launchbadge/sqlx/main/CHANGELOG.md | `sqlx-types` | Feature `"chrono"` retained in 0.9; `time` crate feature is `"time"` (separate); do not mix both |
| `Any` driver removed from default | https://raw.githubusercontent.com/launchbadge/sqlx/main/CHANGELOG.md | `sqlx-pool` | `sqlx::Any` backend requires explicit `"any"` feature in 0.9; not included in `"postgres"` feature |

---

## thiserror — https://docs.rs/thiserror/latest/thiserror/

| Item | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| `#[derive(thiserror::Error)]` | https://docs.rs/thiserror/latest/thiserror/ | `rust-error-handling` | Derive macro that implements `std::error::Error` + `Display` from `#[error("...")]` attributes |
| `#[from]` attribute | https://docs.rs/thiserror/latest/thiserror/ | `rust-error-handling`, `sqlx-errors` | `#[from]` on a variant field generates `From<SourceError>` impl; used for `AppError::Database(#[from] sqlx::Error)` |
| `#[error(transparent)]` | https://docs.rs/thiserror/latest/thiserror/ | `rust-error-handling` | Delegates `Display` and `source()` to the inner error; use for pass-through error variants |
| Source chain | https://docs.rs/thiserror/latest/thiserror/ | `rust-error-handling` | `source()` is automatically implemented when a field is annotated `#[source]` or named `source` |

---

## anyhow — https://docs.rs/anyhow/latest/anyhow/

| Item | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| `anyhow::Result<T>` | https://docs.rs/anyhow/latest/anyhow/ | `rust-error-handling` | Alias for `Result<T, anyhow::Error>`; appropriate in binary targets and scripts, not in library/server-fn paths |
| `anyhow::Context` trait | https://docs.rs/anyhow/latest/anyhow/ | `rust-error-handling` | `.context("message")` adds context to any error; `.with_context(|| ...)` for lazy evaluation |
| `anyhow` vs `thiserror` boundary | https://docs.rs/anyhow/latest/anyhow/ | `rust-error-handling` | `thiserror` for typed error enums crossing API boundaries; `anyhow` for ad-hoc error propagation in bin crates only |

---

## Cargo Workspaces — https://doc.rust-lang.org/cargo/reference/workspaces.html

| Item | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| `workspace.resolver = "2"` | https://doc.rust-lang.org/cargo/reference/workspaces.html | `workspace-architecture` | Resolver v2 required for correct feature unification in Leptos `ssr`/`hydrate` feature splits |
| `workspace.members` glob | https://doc.rust-lang.org/cargo/reference/workspaces.html | `workspace-architecture` | `members = ["crates/*"]` for workspace with many crates; avoid listing crates individually |
| `workspace.dependencies` table | https://doc.rust-lang.org/cargo/reference/workspaces.html | `workspace-architecture` | Shared dependency versions declared once in `[workspace.dependencies]`; member crates use `{ workspace = true }` |
| `workspace.package` | https://doc.rust-lang.org/cargo/reference/workspaces.html | `workspace-architecture` | Common package metadata (authors, edition, license) inherited by member crates |

---

## Cargo Features — https://doc.rust-lang.org/cargo/reference/features.html

| Item | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| `ssr` feature gate | https://doc.rust-lang.org/cargo/reference/features.html | `cargo-leptos-config`, `leptos-hydration-discipline` | Server-only code (DB access, Axum handlers) must be behind `#[cfg(feature = "ssr")]`; prevents WASM build failures |
| `hydrate` feature gate | https://doc.rust-lang.org/cargo/reference/features.html | `cargo-leptos-config`, `leptos-hydration-discipline` | Client-only code (DOM access, browser APIs) must be behind `#[cfg(feature = "hydrate")]` |
| `optional` + `dep:` syntax | https://doc.rust-lang.org/cargo/reference/features.html | `workspace-architecture` | `dep:some-crate` in feature definition prevents the dep name from being a feature itself; avoids implicit feature leakage |
| Weak dependencies | https://doc.rust-lang.org/cargo/reference/features.html | `workspace-architecture` | `some-crate?/feature` only activates the feature if `some-crate` is already enabled; prevents bloating feature-optional deps |

---

## Cargo Resolver — https://doc.rust-lang.org/cargo/reference/resolver.html

| Item | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| Resolver v1 feature unification bug | https://doc.rust-lang.org/cargo/reference/resolver.html | `workspace-architecture` | v1 unifies features across all crates using a dep; can cause `ssr` features to bleed into WASM target unexpectedly |
| Resolver v2 per-crate features | https://doc.rust-lang.org/cargo/reference/resolver.html | `workspace-architecture` | v2 resolves features independently per crate in the dependency graph; required for correct Leptos `ssr`/`hydrate` split |

---

## tower-sessions — https://docs.rs/tower-sessions/latest/tower_sessions/

| Item | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| `SessionManagerLayer` | https://docs.rs/tower-sessions/latest/tower_sessions/ | `auth-session`, `axum-middleware` | Must be added to the Axum router with `.layer(SessionManagerLayer::new(store))`; must come before `AuthManagerLayer` |
| `Session` extractor | https://docs.rs/tower-sessions/latest/tower_sessions/ | `auth-session` | `Session` extracted in handlers to read/write session data; `session.insert(key, value).await?` |
| `PostgresStore` | https://docs.rs/tower-sessions/latest/tower_sessions/ | `auth-session` | Production session store backed by Postgres; `MemoryStore` is test-only |
| `session.flush()` | https://docs.rs/tower-sessions/latest/tower_sessions/ | `auth-session` | Call on logout to invalidate session; do not just remove the auth data key |

---

## axum-login — https://docs.rs/axum-login/latest/axum_login/

| Item | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| `AuthUser` trait | https://docs.rs/axum-login/latest/axum_login/ | `auth-session` | Implement `AuthUser` on the user struct; `id()` must return a stable, unique identifier |
| `AuthnBackend` trait | https://docs.rs/axum-login/latest/axum_login/ | `auth-session` | Implement `AuthnBackend` on the backend struct; defines credential verification logic |
| `AuthManagerLayer` | https://docs.rs/axum-login/latest/axum_login/ | `auth-session`, `axum-middleware` | Added to Axum router; depends on `SessionManagerLayer` being present in the layer stack below it |
| `AuthSession` extractor | https://docs.rs/axum-login/latest/axum_login/ | `auth-session` | Extracted in protected handlers; `auth_session.user` is `Option<User>` |
| Login flow | https://docs.rs/axum-login/latest/axum_login/ | `auth-session` | Call `auth_session.login(&user).await?`; session is updated atomically; session regeneration handled internally |

---

## leptos-use SSR — https://leptos-use.rs/server_side_rendering.html

| Item | URL | Skill / Agent | Fact Encoded |
|---|---|---|---|
| SSR-compatible hooks | https://leptos-use.rs/server_side_rendering.html | `leptos-hydration-discipline` | Not all `leptos-use` hooks work in SSR; hooks that access browser APIs return `None` on server; always check compatibility table |
| `use_window()` on server | https://leptos-use.rs/server_side_rendering.html | `leptos-hydration-discipline` | Returns `None` on server; code that calls `.unwrap()` on the result will panic in SSR |
| Server-side event source | https://leptos-use.rs/server_side_rendering.html | `leptos-hydration-discipline` | `use_event_source` is client-only; wrap usage in `#[cfg(feature = "hydrate")]` or check `is_server()` |
| SSR hydration consistency | https://leptos-use.rs/server_side_rendering.html | `leptos-hydration-discipline` | Hook output must be deterministic between SSR and hydration; using `DateTime::now()` directly in a hook will cause mismatch |
