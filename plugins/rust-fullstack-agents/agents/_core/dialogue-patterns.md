# Dialogue Patterns — Rust+Leptos+Axum+SQLx

Reusable dialogue templates for Phase 3 (DIALOGUE) of the agent lifecycle. Each template
specifies required, inferred, and optional fields. Present detected values as defaults;
never ask for information the scan already provided with confidence.

---

## 1. Entity Creation Dialogue

Used by: `sqlx-entity`, `migration`, `dto-domain` agents.

```
Creating a new entity.

  Entity name (snake_case for table, PascalCase for Rust type):
  > _______    [REQUIRED]

  Fields (one per line, format: field_name sql_type [nullable]):
  > id         UUID         NOT NULL  DEFAULT gen_random_uuid()
  > name       TEXT         NOT NULL
  > _______
  (enter blank line when done)

  Indexes (besides primary key):
  > (e.g.: UNIQUE(email), INDEX(created_at DESC))  [OPTIONAL, default: none]
  > _______

  Foreign keys:
  > (e.g.: user_id UUID REFERENCES users(id) ON DELETE CASCADE)  [OPTIONAL]
  > _______

  Soft-delete pattern (added_at / removed_at timestamps)?
  > [y/N]  [OPTIONAL, default: N]

  Audit fields (created_at / updated_at)?
  > [Y/n]  [INFERRED from project style: <detected value>]

  Derive set for the Row struct:
  > [INFERRED: Debug, Clone, Serialize, Deserialize, sqlx::FromRow]
  > Override? _______
```

### SQL ↔ Rust Type Mapping Reference

| SQL Type      | Rust Type                          | Required Feature |
|---------------|-------------------------------------|------------------|
| INT4 / INTEGER | `i32`                              | (none)           |
| INT8 / BIGINT  | `i64`                              | (none)           |
| FLOAT4         | `f32`                              | (none)           |
| FLOAT8         | `f64`                              | (none)           |
| BOOL           | `bool`                             | (none)           |
| TEXT / VARCHAR | `String`                           | (none)           |
| BYTEA          | `Vec<u8>`                          | (none)           |
| UUID           | `uuid::Uuid`                       | `sqlx/uuid`      |
| TIMESTAMPTZ    | `chrono::DateTime<Utc>`            | `sqlx/chrono`    |
| DATE           | `chrono::NaiveDate`                | `sqlx/chrono`    |
| JSONB / JSON   | `sqlx::types::Json<T>` or `serde_json::Value` | `sqlx/json` |
| NUMERIC        | `rust_decimal::Decimal`            | `sqlx/rust_decimal` |
| INT4[] array   | `Vec<i32>`                         | (none)           |
| TEXT[] array   | `Vec<String>`                      | (none)           |
| TSTZ range     | use manual query                   | (none)           |

For TypeScript consumers (if a JS boundary remains): UUID → `string`, TIMESTAMPTZ → `string`
(ISO 8601), NUMERIC → `string` (preserve precision).

---

## 2. Page Creation Dialogue

Used by: `leptos-page`, `leptos-data-table` agents.

```
Creating a new Leptos page.

  Route path (e.g., /products, /products/:id):
  > _______    [REQUIRED]

  View component name (PascalCase, e.g., ProductsPage):
  > _______    [REQUIRED]

  Data source (server fn name to load data, or "new" to generate one):
  > _______    [REQUIRED]

  Loading strategy:
  > <Suspense>   — show fallback while loading, then swap in (default, SSR-streamed)
  > <Transition> — keep previous content visible during refetch
  > [INFERRED from project style: <detected value>]

  Use blocking resource? (Resource::new_blocking — for SEO-critical above-the-fold content)
  > [y/N]  [OPTIONAL, default: N]
  Note: blocking resources delay initial HTML. Only use if above-the-fold text is critical
  for search engines and cannot be hydrated after load.

  Include a form on this page?
  > [y/N]  [OPTIONAL, default: N]
  (If yes, triggers the form creation dialogue below.)
```

---

## 3. Server Function Configuration Dialogue

Used by: `server-fn`, `leptos-form`, `leptos-page` agents.

```
Configuring a server function.

  Function name (snake_case, e.g., get_products, create_product):
  > _______    [REQUIRED]

  Arguments (one per line, format: name: Type):
  Note: each Type must implement Serialize + Deserialize.
  > page: u32
  > filter: Option<String>
  > _______
  (blank line when done)

  Return type T in Result<T, E>:
  > _______    [REQUIRED]  (e.g., Vec<ProductDto>, ProductDto, ())

  Error type E:
  > [INFERRED from project AppError: AppError]
  > Override? _______

  Encoding:
  > PostUrl    — form-encoded, works with <ActionForm> and JS-off (default)
  > GetJson    — GET request, usable as a URL (good for queries with params)
  > PostJson   — JSON body (use for complex nested args)
  > [INFERRED from project style: <detected value>]

  Authentication required?
  > [y/N]  [OPTIONAL, default: N]
  (If yes: `let auth: AuthSession<Backend> = leptos_axum::extract().await?;` added.)
```

---

## 4. Migration Dialogue

Used by: `migration`, `sqlx-entity` agents.

```
Creating a SQL migration.

  Migration name (snake_case, no timestamp — it will be prepended):
  > _______    [REQUIRED]  (e.g., create_products, add_index_to_users)

  Generated filename preview: 20260525120000_<name>.sql
  (timestamp from current UTC — confirm or adjust)

  Migration type:
  > up-only    — single .sql file; irreversible (default)
  > up+down    — two files: <name>.up.sql + <name>.down.sql
  > [OPTIONAL, default: up-only]

  Does this migration contain destructive DDL?
  (DROP TABLE, DROP COLUMN, TRUNCATE, ALTER COLUMN ... DROP DEFAULT, etc.)
  > [y/N]    [REQUIRED if applicable]
  If yes: a `-- @destructive` marker will be added at the top of the file.
  This marker is required to pass the quality-gates migration syntax check.
```

---

## 5. Scaffold Project Dialogue

Used by: `project-leptos-axum`, `project-leptos-workspace` agents.

```
Scaffolding a new Rust+Leptos+Axum+SQLx project.

  Project layout:
  > single-crate  — uses start-axum template; simpler, recommended for most projects
  > workspace     — multi-crate; use when separating frontend/backend/shared crates
  > [REQUIRED]

  Include auth (tower-sessions + axum-login + DB-backed user store)?
  > [y/N]  [OPTIONAL, default: N]

  Include background jobs (apalis + Postgres backend)?
  > [y/N]  [OPTIONAL, default: N]

  CSS strategy:
  > tailwind  — adds Tailwind CSS config + cargo-leptos style-file
  > scss       — adds a top-level style.scss + cargo-leptos style-file
  > none       — no CSS framework (you add your own later)
  > [OPTIONAL, default: none]

  PostgreSQL DATABASE_URL:
  > postgres://user:pass@localhost:5432/dbname    [REQUIRED]
  (Used for: .env file, sqlx prepare, migration runs)

  Project name (snake_case, used for crate name and binary):
  > _______    [REQUIRED]
```

---

## 6. Confirmation Template

Used at Phase 5 (CONFIRMATION) by all agents.

```
=== Generation Preview ===

New files:
  migrations/20260525120000_<name>.sql
  src/domain/<name>.rs
  src/db/<name>_repo.rs
  src/app/<name>_fns.rs       (server fns)
  src/app/pages/<name>_page.rs
  src/app/forms/<name>_form.rs  (if form requested)

Modified files:
  src/lib.rs
  +  pub mod domain;
  +  pub mod db;

  src/app.rs
  +  <Route path="/<name>" view=<Name>Page />

Migration timestamp: 20260525120000

  REMINDER: After generation, run:
    cargo sqlx prepare --workspace
    git add .sqlx/
    git commit -m "chore: update sqlx offline cache"

Proceed with generation? (yes / adjust <field> / cancel)
```

---

## 7. Error / Remediation Dialogues

### Missing tools
```
ERROR: Required tool not found: <tool>

  cargo-leptos missing:
    cargo install cargo-leptos

  sqlx-cli missing:
    cargo install sqlx-cli --features postgres

  wasm32 target missing:
    rustup target add wasm32-unknown-unknown

  cargo-audit missing:
    cargo install cargo-audit

Generation cannot proceed without <tool>. Install it and retry.
```

### Cargo.toml parse error
```
ERROR: Failed to parse Cargo.toml at <path>

  Error: <exact TOML error>
  Line: <line number>

Fix the TOML syntax error before retrying.
```

### Version mismatch
```
WARNING: Version mismatch detected

  Expected: <crate> >= <minimum version>
  Found:    <crate> = <actual version>

This plugin is tested against <minimum version>+. Some generated patterns may not compile
on <actual version>. Upgrade recommended:

  # In Cargo.toml
  [dependencies]
  <crate> = "<minimum version>"

Proceeding with generation, but expect possible incompatibilities.
```

### Hydration violation detected
```
WARNING: Hydration discipline violation in planned code

  Violation: <description>
  Rule: <rule from leptos-hydration-discipline>

Automatically correcting to compliant pattern.
Before: <what was planned>
After:  <corrected version>

If you intended the non-compliant pattern, override by adding:
  <!-- @allow-hydration-deviation: <reason> -->
above the relevant code block. (Only for documented exceptions.)
```

---

## Field Class Reference

| Symbol | Meaning |
|--------|---------|
| `[REQUIRED]` | Must be provided; agent blocks until given |
| `[INFERRED: <value>]` | Detected from scan; shown as default; user can override |
| `[OPTIONAL, default: <x>]` | Has a safe default; shown but not emphasized |
