# Server Fns + DTO Contract

Companion to the `data-table` skill §11. Expand here when defining a new entity's server-fn surface.

## 1. Module shape

Each entity owns a server-fn module (project layout varies — typical Leptos+Axum project: `crates/web-app/src/server_fns/<area>/<entity>.rs`):

```rust
#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct ListQueryParams { /* page, per_page, search, sort_by, sort_dir, per-entity filters */ }

#[server] pub async fn get_x_list(p: ListQueryParams) -> Result<XListResponse, ServerFnError>;
#[server] pub async fn create_x(req: XCreateRequest) -> Result<XMutationResponse, ServerFnError>;
#[server] pub async fn update_x(id: i32, req: XUpdateRequest) -> Result<XMutationResponse, ServerFnError>;
#[server] pub async fn delete_x(id: i32) -> Result<XDeleteResponse, ServerFnError>;
#[server] pub async fn set_x_active(ids: Vec<i32>, active: bool) -> Result<XBulkSetActiveResponse, ServerFnError>;
```

## 2. Per-fn skeleton

```rust
#[server]
pub async fn get_x_list(p: ListQueryParams) -> Result<XListResponse, ServerFnError> {
    let state = expect_context::<AppState>();
    let mut tx = state.pool.begin().await.map_err(map_db_err)?;

    let resp = domain::x::list_paginated_filtered(&mut tx, p.into()).await
        .map_err(map_domain_err)?;

    tx.commit().await.map_err(map_db_err)?;
    Ok(resp.into())
}
```

Rules:

1. Pull `AppState` (or `PgPool`) from context.
2. Open the transaction inside the server fn — do NOT hold one across `.await` boundaries spanning I/O suspend.
3. Call ONE service method. Service owns validation, permissions, ordering. Repository owns SQL.
4. Commit.
5. Map rows → DTOs and return.

REST handlers (when present) for external clients call the SAME service methods — no duplicated business logic between surfaces.

## 3. DTO contract

```rust
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct XDto {
    pub id:         i32,
    pub is_active:  bool,
    pub is_system:  bool,                  // optional — only if entity has system-row gating
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
    // entity fields …
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct XListResponse {
    pub items:          Vec<XDto>,
    pub total:          i64,
    pub page:           i64,
    pub per_page:       i64,
    pub active_count:   i64,
    pub inactive_count: i64,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct XMutationResponse {
    pub item:           XDto,
    pub active_count:   i64,
    pub inactive_count: i64,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct XBulkSetActiveResponse {
    pub updated:        Vec<XDto>,
    pub skipped_ids:    Vec<i32>,
    pub active_count:   i64,
    pub inactive_count: i64,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct XDeleteResponse {
    pub id:             i32,
    pub active_count:   i64,
    pub inactive_count: i64,
}

impl FacetCounts for XMutationResponse {
    fn active_count(&self)   -> i64 { self.active_count }
    fn inactive_count(&self) -> i64 { self.inactive_count }
}
impl FacetCounts for XBulkSetActiveResponse {
    fn active_count(&self)   -> i64 { self.active_count }
    fn inactive_count(&self) -> i64 { self.inactive_count }
}
impl FacetCounts for XDeleteResponse {
    fn active_count(&self)   -> i64 { self.active_count }
    fn inactive_count(&self) -> i64 { self.inactive_count }
}
```

## 4. Repository expectations

The entity's repository MUST expose:

- `list_paginated_filtered(executor, params) -> (Vec<Row>, total, active_count, inactive_count)`
- `create(executor, req) -> Row`
- `update(executor, id, req) -> Row`
- `delete(executor, id) -> ()`
- `bulk_set_active(executor, ids, active) -> (updated: Vec<Row>, skipped_ids: Vec<i32>, active_count, inactive_count)`

Return full rows from INSERT/UPDATE (`RETURNING *`) so the service can map directly to a DTO.

## 5. SQLx macro discipline

Use `sqlx::query!` / `sqlx::query_as!` (compile-time-checked) when `DATABASE_URL` is set at build time. Use runtime `query`/`query_as` (with positional binds) when offline.

Whitelist sort columns in the service layer — map a Rust enum to a `&'static str` `ORDER BY` fragment. NEVER interpolate user input directly into a query string.

## 6. Error mapping

`#[server]` fns return `ServerFnError`. Map domain errors at the boundary:

```rust
fn map_domain_err(e: DomainError) -> ServerFnError {
    match e {
        DomainError::Validation(msg) => ServerFnError::ServerError(format!("Validation: {msg}")),
        DomainError::NotFound        => ServerFnError::ServerError("Not found".into()),
        DomainError::Conflict        => ServerFnError::ServerError("Conflict".into()),
        DomainError::Unauthorized    => ServerFnError::ServerError("Unauthorized".into()),
        DomainError::Db(_)           => ServerFnError::ServerError("Request failed".into()),
    }
}
```

The `MutationBinder` error toast keys (`"Validation failed"`, `"Unauthorized"`, …) match these substrings so the toast renders the correct copy.
