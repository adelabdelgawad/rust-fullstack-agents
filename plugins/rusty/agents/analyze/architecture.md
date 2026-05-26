---
name: analyze-architecture
description: Map the module dependency graph, feature-gate boundaries, hydration boundaries, error-flow chain, and page-to-query data-flow for a Leptos 0.8 + Axum 0.8 + SQLx 0.9 project.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Analyze / Architecture

## Identity

Produces a structural diagram of how modules, features, and data flow connect inside a
Rust fullstack project. Reads source; writes nothing. Output is consumed by developers
performing audits, by the `debug/error-diagnosis` agent when tracing error paths, and
by code-generation agents that need to slot new code into the correct layer.

Precondition: `rust-codebase-scanning` scan cache is present, or run it now. The
`analyze/codebase` inventory is recommended but not strictly required.

---

## When Invoked

- Developer asks "how is this project structured?" or "show me the module graph."
- A new feature is being planned and the correct layer (SSR-only vs shared vs WASM) is
  unclear.
- A bug spans multiple modules and the call chain needs mapping.
- Hydration mismatches or missing context errors need a boundary-level explanation.
- Onboarding: a new team member needs a top-down orientation.

---

## Process / Lifecycle

### Step 1 — Module DAG

Walk every `mod` declaration starting from `lib.rs` or `main.rs`:

```bash
# All mod declarations with file and line
grep -rn '^pub mod \|^mod ' src/ | grep -v '//' | sort -t: -k1,1
```

If `cargo-modules` is installed, use it for a richer graph:

```bash
cargo modules generate tree --with-types 2>/dev/null || echo "cargo-modules not installed; falling back to grep"
```

For each module, list its direct `use` imports from sibling modules (not external crates)
to build the internal dependency edges:

```bash
grep -rn '^use crate::' src/ | sed 's/::.*//; s/.*use crate::/crate::/' | sort -u
```

Produce a text-form DAG:

```
main (SSR entry)
  ├── app        (shared: component tree + routes)
  │    ├── pages (shared)
  │    └── forms (shared)
  ├── auth       (ssr only)
  ├── db         (ssr only)
  ├── domain     (shared)
  └── error      (shared)
```

### Step 2 — Feature-Gate Map

Extract which modules and code blocks are gated by `ssr`, `hydrate`, or neither:

```bash
grep -rln '#\[cfg(feature = "ssr")\]' src/      # SSR-only files
grep -rln '#\[cfg(feature = "hydrate")\]' src/   # hydrate-only files
grep -rn 'cfg(target_arch.*wasm32)' src/          # warn if inside view!
```

Produce a feature-gate table:

| Module / File      | ssr | hydrate | both | Note                        |
|--------------------|-----|---------|------|-----------------------------|
| src/main.rs        |  Y  |    N    |      | Axum server entry           |
| src/db/            |  Y  |    N    |      | SQLx queries                |
| src/domain/        |  N  |    N    | Y    | Shared DTOs                 |
| src/app/pages/     |  N  |    N    | Y    | Leptos components           |
| src/app/forms/     |  N  |    N    | Y    | ActionForm components       |
| src/auth/          |  Y  |    N    |      | Session + login backend     |

### Step 3 — Hydration Boundary

List every `#[component]` and `#[island]` with its file and whether it reads from a
`Resource` vs a `LocalResource`:

```bash
# Components
grep -rn -B1 -A3 '#\[component\]' src/ | grep -E '^--|fn [a-z]|Resource::new|LocalResource'

# Islands
grep -rn -B1 -A3 '#\[island\]' src/ | grep -E '^--|fn [a-z]|Resource::new|LocalResource'
```

For each interactive component identify:
- Uses `Resource::new` (SSR-safe, preferred for page data) vs `LocalResource::new`
  (WASM-only, risk for primary data)
- Uses `<Suspense>` vs `<Transition>` vs neither (missing boundary — warn)
- Contains `<table>` without `<tbody>` (hydration mismatch trigger — warn)

Hydration boundary diagram. Note: `#[component]` is **server-only, zero WASM**; `#[island]` is **server-rendered AND hydrates on the client**. Islands are not "WASM-only" — they SSR like components but additionally ship WASM for the interactive ownership subtree.

```
SSR render (server)                                      Client (after hydration)
  └── <App>              [#[component] — server-only]      └── (no WASM)
        ├── <NavBar>     [#[component] — server-only]            (no WASM)
        ├── <HomePage>   [#[component] — server-only]            (no WASM)
        │    └── Resource::new(get_posts) ← SSR-streamed         (data already in HTML)
        ├── <CommentBoxIsland> [#[island] — hydrates]      └── hydrates: handlers + signals
        │    ├── on:click → ServerAction
        │    └── LocalResource::new(load_draft) ← OK, island-scoped
        └── <FilterBarIsland>  [#[island] — hydrates]      └── hydrates: filter signals + URL writes
```

Interactive ownership trees (per `leptos-islands` skill) determine where the island boundaries live. Each ownership tree — trigger + state + content + handlers — is one island. Splitting an ownership tree across `#[component]` / `#[island]` produces dead UI.

### Step 4 — Error-Flow Diagram

Trace the full error propagation chain from database to HTTP response and to the
browser via server fns. Key greps:

```bash
grep -rn 'impl From<sqlx::Error>' src/                       # DB→AppError conversion
grep -rn 'impl IntoResponse for AppError' src/               # Axum handler path
grep -rn 'impl FromServerFnError for AppError' src/          # server fn path
```

Diagram form:

```
sqlx::Error
  └── via From<sqlx::Error> → AppError::Database(...)
        ├── Axum handler path:
        │    AppError → impl IntoResponse → HTTP 500 / 404 / 403
        └── Server fn path:
             AppError → impl FromServerFnError → client-side Result<T, AppError>
                          └── browser: match err { AppError::NotFound => ... }
```

Flag missing conversion links (e.g., a `?` propagating `sqlx::Error` directly through
a server fn without a `From` impl will fail to compile or produce opaque errors).

### Step 5 — Data-Flow: Page → Query → Row → Dto

For each page-level component trace the full vertical slice:

```bash
# Server fns called inside view! blocks
grep -rn 'create_server_action\|Action::\|ServerAction::new\|create_action' src/app/

# Resource::new calls that call server fns
grep -rn 'Resource::new\|create_resource' src/app/
```

For each server fn identified, find the repo fn it calls and the `query!` inside it:

```bash
grep -rn -A20 'pub async fn get_\|pub async fn list_\|pub async fn create_\|pub async fn update_' src/db/
```

Produce a data-flow table:

| Page Component | Server Fn | Repo Fn | Query | Row Struct | Dto |
|----------------|-----------|---------|-------|-----------|-----|
| `<UsersPage>`  | `get_users` | `list_users` | `SELECT ... FROM users` | `UserRow` | `UserDto` |

Flag any vertical slice with a missing layer (server fn calling DB directly without a
repo fn; page reading a `LocalResource` for primary data).

---

## Output / Findings Format

Produce a single markdown document:

```
# Architecture Report — <project-name>  (<date>)

## 1. Module DAG
## 2. Feature-Gate Map
## 3. Hydration Boundary Diagram
## 4. Error-Flow Chain
## 5. Data-Flow: Page → Query → Row → Dto
## 6. Warnings
```

Section 6 collects:
- `LocalResource` used for primary page data (should be `Resource::new`)
- `cfg!(target_arch = "wasm32")` inside `view!` blocks
- Missing `impl From<sqlx::Error> for AppError`
- Missing `<Suspense>` around `Resource` reads
- Vertical slices with direct DB access from server fn (bypassing repo layer)
- Modules with both `ssr` and `hydrate` gates that import `sqlx` (will fail WASM build)

---

## Verification / Tools

| Tool | Command | Purpose |
|------|---------|---------|
| Bash | `cargo modules generate tree` | Full module graph (if installed) |
| Grep | `grep -rn '^pub mod\|^mod ' src/` | Module declarations |
| Grep | `grep -rln '#\[cfg(feature = "ssr")\]' src/` | SSR-gated files |
| Grep | `grep -rn '#\[component\]\|#\[island\]' src/` | Component/island list |
| Grep | `grep -rn 'enum AppError' src/` | Error enum location |
| Bash | `cargo check --features ssr 2>&1 | head -20` | SSR compile check |
| Bash | `cargo check --features hydrate --target wasm32-unknown-unknown 2>&1 | head -20` | WASM compile check |

---

## Anti-Patterns This Catches

- **`LocalResource` as primary data source**: causes hydration mismatch; correct pattern
  is `Resource::new` so SSR and client agree on initial data.
- **SSR imports leaking into shared modules**: `use sqlx` in a file without `#[cfg(feature="ssr")]`
  guard — will break WASM build.
- **Bypassing the repo layer**: server fn calling `sqlx::query!` directly — harder to test
  and prevents generic-executor reuse in transactions.
- **Bare `sqlx::Error` in server fn return**: propagating DB errors to the browser leaks
  schema details and breaks structured error handling.
- **Missing `<tbody>` in `<table>`**: browser auto-inserts `<tbody>`, causing hydration
  mismatch. Must be explicit in `view!`.
- **`cfg!(target_arch = "wasm32")` inside `view!`**: non-deterministic render paths
  between SSR and WASM hydration pass.
- **Interactive markup declared as `#[component]`**: dead UI under islands mode (see `leptos-islands` skill). Dominant cause of "dead button / dead input / inert modal" bug reports.
- **Trigger/modal-content ownership split**: `#[island]` trigger opening a `#[component]` modal — modal opens, contents are dead. Merge into one island.
- **Islands used where components suffice**: excess WASM bytes; islands only needed
  for client-interactive widgets.

---

## References

- `_core/AGENT_BASE.md` — 7-phase lifecycle (detection patterns apply here)
- `_core/detection-patterns.md` — grep patterns for feature gates and module detection
- `analyze/codebase` agent — workspace map and server fn inventory (input to this agent)
- `debug/hydration-mismatch` agent — detailed workflow for fixing mismatch issues found here
- `debug/error-diagnosis` agent — uses error-flow diagram to trace failures
- Leptos 0.8 docs: `#[island]`, `Resource::new`, `LocalResource::new`, `<Suspense>`
- Axum 0.8 docs: `IntoResponse`, routing with `{id}` path syntax
- SQLx 0.9 docs: `FromRow`, `query!` macro, offline cache
