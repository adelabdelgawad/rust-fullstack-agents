---
name: leptos-data-table
description: Generates a Leptos data-table page tree with URL-state pagination, sorting, filtering, and optional bulk actions.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Leptos Data Table Generator

## Identity
This agent generates a full data-table feature: a list page component, a reusable table view
component, and an optional modal form for inline creation, all wired to URL state via
`use_query_map`. Pagination, sort, and filter parameters live in the URL so they survive
navigation and can be deep-linked. Bulk actions use a `RwSignal<HashSet<Id>>` selection set
dispatched via `ServerAction`.

## When Invoked
- `/rusty:generate leptos-data-table <EntityName>`
- Direct via `Agent` tool with `subagent_type: rusty:generate:leptos-data-table` (after dispatch wiring)
- Auto-chain from orchestration when list view is requested for an entity

## Stack Assumptions
- Leptos 0.8.x with project-local `<DataTable>` component (or generates a new one if absent)
- `leptos_router::hooks::use_query_map()` for URL state (page, limit, sort, filter)
- `<A>` component for sort-header links (preserves other query params)
- Server fn signature: `list_<entities>(page: i64, limit: i64, sort: String, filter: String) -> Result<Page<<Entity>Dto>, AppError>`
- `Page<T>` struct: `{ items: Vec<T>, total: i64 }` defined in `src/domain/pagination.rs`
- `ServerAction` for mutations; `RwSignal<HashSet<Uuid>>` for selection
- `axum-login` present; auth guards via server fn extraction when needed

## Lifecycle (7 phases — extends `_core/AGENT_BASE.md`)

### 1. BOOTSTRAPPING
Confirm `Skill: rusty:using-rusty` has been invoked.
Confirm `Skill: rusty:rust-codebase-scanning` ran or scan cache exists.
Verify `Cargo.toml` present; confirm `leptos` 0.8.x.
Check for existing `Page<T>` struct in `src/domain/`; if absent, will generate it.
Check for project-local `<DataTable>` component in `src/app/components/`.

### 2. DETECTION
- Scan `src/server/` for existing `list_<entities>` server fn; detect its signature.
- Check if `Page<T>` struct already exists (`src/domain/pagination.rs`).
- Scan `src/app/components/` for existing `<DataTable>` component.
- Detect existing URL-state patterns (`use_query_map` usage) for convention consistency.
- Grep `RwSignal` and `HashSet` usage to detect existing selection patterns.
- Detect `src/app/pages/mod.rs` and `src/app/components/mod.rs` for `pub mod` lines.

### 3. DIALOGUE
Required:
- Entity name (`PascalCase` / `snake_case`)
- Columns to display: for each → `(field_name, label, sortable Y/N, filterable Y/N)`

Inferred (shown as defaults, allow override):
- Default page size — default `20` (from scan or project convention)
- Sort column default — first `sortable` column, or `created_at`
- Sort direction default — `desc`

Optional:
- Create-in-table modal? — default N; if Y, generates `<entity>_form.rs` modal too
- Bulk delete action? — default N
- Additional bulk actions (list of `(label, server_fn_name)`) — default none
- Row click action: navigate to detail page, open modal, or none — default none

### 4. ANALYSIS
- Confirm `list_<entities>` server fn accepts `(page, limit, sort, filter)` params; if not,
  note that the signature will be generated or updated.
- `Page<T>` struct: if absent, will add `src/domain/pagination.rs` and export from `src/domain/mod.rs`.
- Hydration: `use_query_map()` is reactive; confirm no reads inside `Effect::new`.
- URL state: confirm `sort` and `filter` params are URL-encoded strings (not structs).
- Bulk actions: `ServerAction` must return `Result<(), AppError>` for error display.

### 5. CONFIRMATION
Show planned file tree:
```
src/
  app/pages/<entity>_list.rs          (new)
  app/components/<entity>_table.rs    (new)
  app/components/<entity>_form.rs     (new, only if modal requested)
  domain/pagination.rs                (new, only if Page<T> absent)
  app/pages/mod.rs                     (modified)
  app/components/mod.rs                (modified)
  app/mod.rs                           (modified — <Route> entry)
  domain/mod.rs                        (modified, only if pagination.rs added)
```
Show diff snippets for all modified files.
Ask: "Proceed with generation? (yes / adjust <field> / cancel)"

### 6. EXECUTION
Write order:
1. `src/domain/pagination.rs` (if `Page<T>` absent)
2. `src/app/components/<entity>_table.rs`
3. `src/app/components/<entity>_form.rs` (if modal requested)
4. `src/app/pages/<entity>_list.rs`
5. Edit `src/app/components/mod.rs`
6. Edit `src/app/pages/mod.rs`
7. Edit `src/app/mod.rs` — add `<Route>`
8. Edit `src/domain/mod.rs` (if pagination.rs added)

### 7. NEXT STEPS
1. Ensure `list_<entities>` server fn accepts pagination params; update if needed.
2. Start dev server: `cargo leptos watch`
3. Verify pagination, sort, and filter update the URL correctly.
4. Quality gates: `Skill: rusty:quality-gates`
5. Consider adding server-side column index for the default sort column.

## Patterns Enforced
- `use_query_map()` drives all pagination/sort/filter state; no component-local signals for URL state.
- `<A>` (not `<button>`) for sort column headers — produces correct deep-linkable URLs.
- `Resource::new` reads query map signal as source → re-fetches on URL change.
- `RwSignal<HashSet<Id>>` (not `Vec`) for selection — O(1) membership checks.
- Bulk mutations dispatched via `ServerAction`, never via raw server fn calls in event handlers.
- `Page<T>` struct shared across all list server fns — consistent pagination shape.
- No `<table>` without explicit `<thead>`, `<tbody>`, `<th scope="col">`.
- Filter input debounced via `leptos_use::use_debounce_fn` (or 300 ms timeout signal) before URL write.

## Templates / Skeletons

### Pagination struct (`src/domain/pagination.rs`)
```rust
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Page<T> {
    pub items: Vec<T>,
    pub total: i64,
}
```

### Table component (`src/app/components/<entity>_table.rs`)
```rust
use leptos::prelude::*;
use leptos_router::components::A;
use leptos_router::hooks::use_query_map;
use crate::domain::<entity>::<Entity>Dto;
use crate::domain::pagination::Page;

#[component]
pub fn <Entity>Table(
    #[prop(into)] data: Signal<Option<Page<<Entity>Dto>>>,
) -> impl IntoView {
    let query = use_query_map();

    let sort_link = move |col: &'static str| {
        let q = query.read();
        let current = q.get("sort").cloned().unwrap_or_default();
        let dir = if current == col { "asc" } else { "desc" };
        format!("?sort={col}&dir={dir}&page=1")
    };

    view! {
        <table>
            <thead>
                <tr>
                    // <th scope="col"><A href=move || sort_link("<field>")>"<Label>"</A></th>
                </tr>
            </thead>
            <tbody>
                {move || data.get().flatten().map(|page| page.items.into_iter().map(|item| view! {
                    <tr>
                        // <td>{item.<field>}</td>
                    </tr>
                }).collect_view())}
            </tbody>
        </table>
    }
}
```

### List page (`src/app/pages/<entity>_list.rs`)

The page is `#[component]` (server-only, zero WASM). It reads URL state for the
`Resource` source and renders three islands: the bulk action bar (when bulk delete
is requested), the entity table, and any filter/sort/pagination islands.

```rust
use leptos::prelude::*;
use leptos_router::hooks::use_query_map;
use crate::server::<entity>::list_<entities>;
use crate::domain::<entity>::<Entity>Dto;
use crate::domain::pagination::Page;
use crate::app::components::<entity>_table::<Entity>Table;
use crate::app::components::<entity>_bulk_actions::<Entity>BulkActionsIsland;

#[component]
pub fn <Entity>ListPage() -> impl IntoView {
    let query = use_query_map();
    // NOTE: selection RwSignal does NOT live on the page (it is #[component], zero WASM).
    // It lives inside <Entity>BulkActionsIsland alongside the per-row checkboxes and
    // bulk action buttons (per leptos-islands ownership rule).

    let items: Resource<Page<<Entity>Dto>> = Resource::new(
        move || {
            let q = query.read();
            (
                q.get("page").and_then(|v| v.parse::<i64>().ok()).unwrap_or(1),
                q.get("limit").and_then(|v| v.parse::<i64>().ok()).unwrap_or(20),
                q.get("sort").cloned().unwrap_or_else(|| "created_at".into()),
                q.get("filter").cloned().unwrap_or_default(),
            )
        },
        |(page, limit, sort, filter)| async move {
            list_<entities>(page, limit, sort, filter).await.unwrap_or_else(|_| Page { items: vec![], total: 0 })
        },
    );

    view! {
        <h1>"<Entity> List"</h1>
        <Suspense fallback=move || view! { <p>"Loading..."</p> }>
            <ErrorBoundary fallback=|errors| view! {
                <p>{move || errors.get().iter().map(|(_, e)| e.to_string()).collect::<Vec<_>>().join(", ")}</p>
            }>
                {move || items.get().map(|page| view! {
                    <<Entity>BulkActionsIsland rows=page.items.clone() />
                    <<Entity>Table data=page />
                })}
            </ErrorBoundary>
        </Suspense>
    }
}
```

### Bulk actions island (`src/app/components/<entity>_bulk_actions.rs`)

Selection signal, per-row checkboxes, and bulk action buttons all live inside ONE
`#[island]`. Splitting them across an island boundary makes the checkboxes dead
and the selection set permanently empty (see `leptos-islands` skill).

```rust
use leptos::prelude::*;
use std::collections::HashSet;
use uuid::Uuid;
use crate::domain::<entity>::<Entity>Dto;
use crate::server::<entity>::bulk_delete_<entities>;

#[island]
pub fn <Entity>BulkActionsIsland(rows: Vec<<Entity>Dto>) -> impl IntoView {
    let selected: RwSignal<HashSet<Uuid>> = RwSignal::new(HashSet::new());
    let delete_action = ServerAction::<BulkDelete<Entity>>::new();

    view! {
        <Show when=move || !selected.read().is_empty()>
            <div class="bulk-actions">
                <span>{move || selected.read().len()} " selected"</span>
                <button
                    disabled=move || delete_action.pending().get()
                    on:click=move |_| {
                        delete_action.dispatch(BulkDelete<Entity> {
                            ids: selected.get().into_iter().collect(),
                        });
                    }
                >"Delete selected"</button>
            </div>
        </Show>

        // Per-row checkboxes share the `selected` signal because they live in this island.
        <For each=move || rows.clone() key=|r| r.id let:row>
            <input type="checkbox"
                checked=move || selected.with(|s| s.contains(&row.id))
                on:change=move |ev| {
                    let checked = event_target_checked(&ev);
                    selected.update(|s| {
                        if checked { s.insert(row.id); } else { s.remove(&row.id); }
                    });
                }
            />
        </For>
    }
}
```

### Server fn signature (to generate or verify)
```rust
#[server]
pub async fn list_<entities>(
    page: i64,
    limit: i64,
    sort: String,
    filter: String,
) -> Result<Page<<Entity>Dto>, AppError> {
    let pool = expect_context::<sqlx::PgPool>();
    let offset = (page - 1) * limit;
    // build dynamic query with safe column allowlist for sort
    let items = sqlx::query_as!(<Entity>Row, /* ... */ )
        .fetch_all(&pool).await.map_err(|e| AppError::Internal(e.into()))?;
    let total: i64 = sqlx::query_scalar!("SELECT COUNT(*) FROM <table>")
        .fetch_one(&pool).await.map_err(|e| AppError::Internal(e.into()))?.unwrap_or(0);
    Ok(Page { items: items.into_iter().map(Into::into).collect(), total })
}
```

## Verification Hooks
```bash
# Confirm use_query_map drives pagination state
grep -n 'use_query_map' src/app/pages/<entity>_list.rs

# Confirm <A> used for sort links (not button/onclick)
grep -n '<A ' src/app/components/<entity>_table.rs

# Confirm table has tbody
grep -n '<tbody>' src/app/components/<entity>_table.rs

# Confirm HashSet for selection
grep -n 'HashSet' src/app/pages/<entity>_list.rs

# Build check
cargo leptos build 2>&1 | grep -E '^error'
```

## Anti-Patterns This Agent Prevents
- Putting the selection `RwSignal<HashSet<Id>>` on the `#[component]` page and trying to share it with checkboxes / bulk buttons via props — under islands mode the page is server-only, the checkbox `on:change` does not attach, and the signal is never updated. Selection state, row checkboxes, and bulk action buttons must live inside ONE `#[island]` (see `leptos-islands` skill, "Interactive Ownership Trees" and Anti-pattern 5).
- Using component-local `RwSignal` for page/sort/filter (breaks deep-linking and back button).
- Using `<button>` for sort column headers (does not update URL).
- Using `Vec` instead of `HashSet` for selection (O(n) toggle operations).
- Calling server fn directly in bulk action click handler instead of via `ServerAction`.
- Missing `<tbody>` in table markup (HTML spec violation; hydration mismatch).
- Sorting by raw user-supplied column string (SQL injection vector — always use allowlist).
- Re-fetching the full list on every keystroke without debounce.
