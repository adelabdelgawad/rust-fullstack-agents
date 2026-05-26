---
name: data-table
description: Build server-side paginated, sortable, filterable data tables in Leptos without TanStack. Trigger keywords: data table, pagination, sort, filter, table, list view, bulk action, search, Resource, page query.
---

# Data Table

## When to Use

- When generating any list view that supports pagination, filtering, or sorting.
- When a component needs to read page/filter state from URL query params.
- When building a CRUD admin panel with bulk selection and row actions.
- NOT for tiny static lists (< 20 items, no pagination) — use a plain `<For>` component.
- NOT with `LocalResource` for the data fetcher — see Anti-Patterns.

---

## Core Patterns

### 1. State Signals

Define all table state as signals at the page level. Pass as props or provide via context.

```rust
// src/app/pages/users_page.rs
use leptos::*;
use leptos_router::hooks::use_query_map;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum UserCol { Name, Email, CreatedAt }

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SortDir { Asc, Desc }

#[component]
pub fn UsersPage() -> impl IntoView {
    let query   = use_query_map();
    let page    = Signal::derive(move || {
        query.with(|q| q.get("page").and_then(|v| v.parse::<u32>().ok()).unwrap_or(1))
    });
    let filter  = Signal::derive(move || {
        query.with(|q| q.get("filter").cloned().unwrap_or_default())
    });
    let sort    = create_rw_signal::<Option<(UserCol, SortDir)>>(None);
    let selected = create_rw_signal::<std::collections::HashSet<uuid::Uuid>>(Default::default());

    // ...
}
```

### 2. Resource for Data Fetching

```rust
let users_resource = Resource::new(
    move || (page.get(), filter.get(), sort.get()),
    |(page, filter, sort)| async move {
        fetch_users_page(page, filter, sort).await
    },
);
```

`Resource::new` tracks the tuple signal; any change to `page`, `filter`, or `sort`
automatically triggers a refetch. This is SSR-compatible.

### 3. Server Fn for Paginated Data

```rust
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PageParams {
    pub page:   u32,
    pub limit:  u32,
    pub filter: String,
    pub sort:   Option<String>,
    pub dir:    Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Page<T> {
    pub items:       Vec<T>,
    pub total:       i64,
    pub page:        u32,
    pub total_pages: u32,
}

#[server]
pub async fn fetch_users_page(
    page: u32,
    filter: String,
    sort: Option<(String, String)>,
) -> Result<Page<UserDto>, AppError> {
    let pool: sqlx::PgPool = leptos_axum::extract().await?;
    let limit: i64 = 20;
    let offset: i64 = ((page.saturating_sub(1)) as i64) * limit;

    let filter_pat = format!("%{}%", filter.to_lowercase());

    let rows = sqlx::query_as!(
        UserRow,
        r#"
        SELECT id, email, created_at, password_hash
        FROM users
        WHERE lower(email) LIKE $1
        ORDER BY created_at DESC
        LIMIT $2 OFFSET $3
        "#,
        filter_pat, limit, offset
    )
    .fetch_all(&pool)
    .await?;

    let total: i64 = sqlx::query_scalar!(
        "SELECT COUNT(*) FROM users WHERE lower(email) LIKE $1",
        filter_pat
    )
    .fetch_one(&pool)
    .await?
    .unwrap_or(0);

    Ok(Page {
        items:       rows.into_iter().map(UserDto::from).collect(),
        total,
        page,
        total_pages: ((total as f64) / (limit as f64)).ceil() as u32,
    })
}
```

### 4. DataTable Component

```rust
// src/app/components/data_table.rs
use leptos::*;

#[component]
pub fn DataTable<T, F, V>(
    rows:    Vec<T>,
    columns: Vec<ColumnDef<T>>,
    row_key: F,
    #[prop(optional)] on_select: Option<Callback<uuid::Uuid>>,
) -> impl IntoView
where
    T: 'static + Clone,
    F: Fn(&T) -> uuid::Uuid + 'static,
    V: IntoView + 'static,
{
    view! {
        <table class="data-table">
            <thead>
                <tr>
                    {columns.iter().map(|col| view! {
                        <th>{col.label.clone()}</th>
                    }).collect_view()}
                </tr>
            </thead>
            <tbody>
                <For
                    each=move || rows.clone()
                    key=move |row| row_key(row)
                    children=move |row| {
                        view! {
                            <tr>
                                {columns.iter().map(|col| view! {
                                    <td>{(col.render)(&row)}</td>
                                }).collect_view()}
                            </tr>
                        }
                    }
                />
            </tbody>
        </table>
    }
}
```

Always include `<tbody>` — Leptos hydration mismatches on `<table>` without it (quality-gates step 7 catches this).

### 5. Sortable Column Headers

```rust
#[component]
fn SortableHeader(
    label: &'static str,
    col:   UserCol,
    sort:  RwSignal<Option<(UserCol, SortDir)>>,
) -> impl IntoView {
    let on_click = move |_| {
        sort.update(|s| {
            *s = match s {
                Some((c, SortDir::Asc))  if *c == col => Some((col, SortDir::Desc)),
                Some((c, SortDir::Desc)) if *c == col => None,
                _                                      => Some((col, SortDir::Asc)),
            };
        });
    };
    view! {
        <th class="sortable" on:click=on_click>
            {label}
            {move || sort.get().and_then(|(c, d)| (c == col).then_some(
                if d == SortDir::Asc { " ▲" } else { " ▼" }
            ))}
        </th>
    }
}
```

### 6. URL Sync for Pagination

Write page changes to the URL so back/forward and link-sharing work.

```rust
use leptos_router::hooks::use_navigate;

let navigate = use_navigate();

let go_to_page = move |p: u32| {
    navigate(
        &format!("/users?page={p}&filter={}", filter.get()),
        Default::default(),
    );
};
```

Read from URL via `use_query_map()` (pattern in §1 above).

### 7. Mutation + Refetch

After create/edit/delete, increment a version signal to trigger the resource refetch.

```rust
let version  = create_rw_signal(0u32);
let resource = Resource::new(
    move || (page.get(), filter.get(), version.get()),
    |(page, filter, _version)| async move { fetch_users_page(page, filter, None).await },
);

// After a successful ActionForm submission:
let create_action = create_server_action::<CreateUser>();
Effect::new(move |_| {
    if create_action.version().get() > 0 {
        version.update(|v| *v += 1);
    }
});
```

### 8. Bulk Actions

```rust
let selected: RwSignal<std::collections::HashSet<uuid::Uuid>> = Default::default();

// Row checkbox:
view! {
    <input type="checkbox"
        checked=move || selected.with(|s| s.contains(&row.id.0))
        on:change=move |ev| {
            let checked = event_target_checked(&ev);
            selected.update(|s| {
                if checked { s.insert(row.id.0); } else { s.remove(&row.id.0); }
            });
        }
    />
}

// Bulk delete button:
let bulk_delete = create_server_action::<BulkDeleteUsers>();
view! {
    <Show when=move || !selected.with(HashSet::is_empty)>
        <button on:click=move |_| {
            bulk_delete.dispatch(BulkDeleteUsers {
                ids: selected.get().into_iter().collect()
            });
        }>"Delete selected"</button>
    </Show>
}
```

---

## Anti-Patterns to Block

- **`LocalResource` for table data**: defeats SSR — the table renders empty on first
  load, hurting SEO and causing hydration mismatches. Use `Resource::new`.

- **Client-side filtering of a full dataset**: loading all rows then filtering in JS.
  Filter and paginate server-side with LIMIT/OFFSET in the SQL query.

- **Hardcoded ORDER BY column strings**: SQL injection risk. Whitelist sort columns with
  a Rust enum and `match` to a `&'static str`, never interpolate user input directly.

- **No `<tbody>` in `<table>`**: Leptos hydration mismatch. All `<tr>` rows must be
  inside `<tbody>` (quality-gates step 7 will catch this).

- **Storing page/filter state only in local signals**: breaks URL sharing and browser
  history. Write to URL via `use_navigate()` or `<A href=...>`.

- **Re-creating `Resource` on every render**: define the resource at page/route
  component level, not inside inner components.

---

## Verification Hooks

### Hook 1 — No LocalResource for table data
```bash
grep -rn 'LocalResource::new\|create_local_resource' src/ \
  | grep -i 'table\|list\|page\|fetch' \
  | grep -v '// @browser-only'
```
**Fails when**: `LocalResource` is used for paginated/filtered data.
**Remediation**: replace with `Resource::new`.

### Hook 2 — All tables have tbody
```bash
grep -rn '<table' src/ | grep -v '<tbody'
```
**Fails when**: a `<table>` tag exists without a corresponding `<tbody>` on the same
or nearby lines.
**Remediation**: wrap `<tr>` rows in `<tbody>`.

### Hook 3 — No raw sort column string interpolation
```bash
grep -rn 'ORDER BY.*format!\|ORDER BY.*{sort' src/
```
**Fails when**: sort column names are string-interpolated into SQL.
**Remediation**: match enum variant to `&'static str` before inserting into query.

### Hook 4 — Page state sourced from URL
```bash
grep -rn 'use_query_map\|use_params_map' src/ | grep -i 'page\|filter\|sort'
```
**Note**: at least one call per data table page component is expected. Absence may mean
page state is not synced to URL.

---

## References

- `quality-gates` — Step 7 hydration lint checks for `<table>` without `<tbody>` and
  `LocalResource` without `@browser-only`.
- `rust-error-handling` — `AppError` for server fn failures in `fetch_users_page`.
- `dto-domain` — `UserDto` and `Page<T>` are the correct wire types; never return `Row`.
- `debug` — use `RUST_LOG=debug` + network tab to diagnose SSR/hydration mismatches
  in table rendering.
- [Leptos `Resource` docs](https://docs.rs/leptos/latest/leptos/reactive/graph/struct.Resource.html)
