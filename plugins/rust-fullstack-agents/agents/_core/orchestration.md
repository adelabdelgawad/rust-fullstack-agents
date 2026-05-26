# Orchestration — Multi-Agent Chains

This document defines how agents compose into chains. Individual agents do their piece;
this document governs the hand-off between them.

---

## 1. Fullstack Entity Chain

Triggered by: `/rust-fullstack-agents:generate fullstack <entity>`

This is the primary compound operation: it generates every layer of the stack for a new
domain entity in a single coordinated run.

### Chain Order

```
1. migration          →  migrations/<timestamp>_create_<entity>.sql
2. dto-domain         →  src/domain/<entity>.rs
                         (Row struct with sqlx::FromRow + Dto struct with Serialize+Deserialize)
3. sqlx-entity        →  src/db/<entity>_repo.rs
                         (CRUD functions: insert, get_by_id, list, update, delete)
4. server-fn (×4)     →  src/app/<entity>_fns.rs
                         (create_<entity>, get_<entity>, list_<entity>s, update_<entity>,
                          delete_<entity> — adjust set in dialogue)
5. leptos-page        →  src/app/pages/<entity>_page.rs
                         (read page: Resource + <Suspense> + list/detail view)
6. leptos-form        →  src/app/forms/<entity>_form.rs
                         (create/edit form: <ActionForm> + ServerAction)
7. route registration →  src/app.rs  (add <Route> entries)
8. mod declarations   →  src/lib.rs  (add pub mod lines)
9. quality-gates      →  run full gate suite; surface failures; BLOCK if any fail
10. present           →  show all generated file paths + next steps
```

### Shared Context Object

The entity struct is defined once (in the DIALOGUE phase) and flows through every step.
Every downstream agent reads from this shared context — no re-asking.

```
SharedContext {
  entity_name_snake: String,        // "product"
  entity_name_pascal: String,       // "Product"
  table_name: String,               // "products"
  migration_timestamp: String,      // "20260525120000"
  fields: Vec<FieldDef>,            // [(name, sql_type, rust_type, nullable, default)]
  indexes: Vec<IndexDef>,
  foreign_keys: Vec<FkDef>,
  soft_delete: bool,
  audit_fields: bool,
  derive_set: Vec<String>,          // ["Debug","Clone","Serialize","Deserialize","sqlx::FromRow"]
  error_type: String,               // "AppError"
  auth_required: bool,
  server_fn_encoding: String,       // "PostUrl"
  form_included: bool,
  route_path: String,               // "/products"
}
```

### Error Recovery

If any step fails:
1. Record the failing step and error.
2. Do NOT roll back already-written files.
3. Report: "Step N failed. Files written so far: [list]. Fix the error and re-run from step N."
4. Provide the exact error + suggested fix.
5. Do not skip steps; re-running must restart from the failed step.

---

## 2. Project Bootstrap Chain

Triggered by: `/rust-fullstack-agents:scaffold project`

```
1. project-leptos-axum    →  scaffold start-axum single-crate project
                              (or project-leptos-workspace if workspace selected)
2. docker-infrastructure  →  (optional) Postgres + Leptos binary + Nginx compose file
3. module-auth            →  (optional) tower-sessions + axum-login + DB user store
4. module-background-jobs →  (optional) apalis worker registration + job table migration
5. quality-gates          →  run gate suite on the scaffolded project
6. present                →  next steps: DATABASE_URL → migrate → cargo leptos watch
```

Each optional step is only included if the user said "yes" in the scaffold dialogue.

---

## 3. Type-Mapping Table

Used consistently across migration → DTO → repo → server-fn → form layers.

| SQL Type       | Rust Type (Row/Repo)           | Wire Type (Dto/Server Fn)      | TS Type (JS consumers) |
|----------------|-------------------------------|-------------------------------|------------------------|
| INT4 / INTEGER  | `i32`                         | `i32`                         | `number`               |
| INT8 / BIGINT   | `i64`                         | `i64`                         | `number`               |
| FLOAT4          | `f32`                         | `f32`                         | `number`               |
| FLOAT8          | `f64`                         | `f64`                         | `number`               |
| BOOL            | `bool`                        | `bool`                        | `boolean`              |
| TEXT / VARCHAR  | `String`                      | `String`                      | `string`               |
| UUID            | `uuid::Uuid`                  | `uuid::Uuid`                  | `string`               |
| TIMESTAMPTZ     | `chrono::DateTime<Utc>`       | `chrono::DateTime<Utc>`       | `string` (ISO 8601)    |
| DATE            | `chrono::NaiveDate`           | `chrono::NaiveDate`           | `string` (ISO 8601)    |
| JSONB typed     | `sqlx::types::Json<T>`        | `T` (unwrapped in Dto)        | inferred from T        |
| JSONB untyped   | `serde_json::Value`           | `serde_json::Value`           | `unknown`              |
| NUMERIC         | `rust_decimal::Decimal`       | `rust_decimal::Decimal`       | `string`               |
| BYTEA           | `Vec<u8>`                     | `Vec<u8>`                     | `string` (base64)      |
| TEXT[]          | `Vec<String>`                 | `Vec<String>`                 | `string[]`             |
| INT4[]          | `Vec<i32>`                    | `Vec<i32>`                    | `number[]`             |
| nullable column | wrap in `Option<T>`           | wrap in `Option<T>`           | `T \| null`            |

Notes:
- `sqlx::types::Json<T>` requires the `json` SQLx feature.
- `uuid::Uuid` requires the `uuid` SQLx feature.
- `chrono::DateTime<Utc>` requires the `chrono` SQLx feature.
- `rust_decimal::Decimal` requires the `rust_decimal` SQLx feature.
- Always use typed `Json<T>` wrappers when the JSONB column's shape is known; prefer
  `serde_json::Value` only for truly untyped/dynamic payloads.

---

## 4. Agent Routing by Intent

When the orchestrator receives a compound request, it decomposes it to constituent agents:

| User intent                            | Primary agent(s)                                  | Supporting skills                    |
|----------------------------------------|--------------------------------------------------|--------------------------------------|
| "create entity / table"                | `sqlx-entity`, `migration`, `dto-domain`          | `sqlx-query`, `sqlx-types`           |
| "add page"                             | `leptos-page`                                    | `leptos-component`, `leptos-data-loading` |
| "add form"                             | `leptos-form`                                    | `leptos-action-form`, `leptos-server-fn` |
| "add server fn"                        | `server-fn`                                      | `leptos-server-fn`, `rust-error-handling` |
| "add Axum handler"                     | `axum-handler`                                   | `axum-handler` skill, `rust-error-handling` |
| "add websocket endpoint"               | `websocket`                                      | `axum-websocket`                     |
| "add background / scheduled job"       | `background-job`                                 | `background-jobs`                    |
| "add auth"                             | `auth-scaffold`                                  | `auth-session`                       |
| "add migration"                        | `migration`                                      | `sqlx-migrations`, `sqlx-types`      |
| "scaffold project"                     | `project-leptos-axum`                            | `workspace-architecture`, `cargo-leptos-config` |
| "generate fullstack"                   | (full chain, see §1 above)                       | all relevant skills                  |
| "review code"                          | `code-quality`, `security`, `performance`, `patterns-compliance` | `quality-gates` |
| "review hydration"                     | `hydration`                                      | `leptos-hydration-discipline`        |
| "fix bug"                              | `error-diagnosis`                                | `debug` skill                        |
| "analyze codebase"                     | `codebase`                                       | `rust-codebase-scanning`             |

---

## 5. Automatic Post-Generation Chain

After any `generate` command completes, the orchestrator automatically chains:

```
GENERATE (done)
  → review/patterns-compliance  (on touched .rs files)
  → fix violations               (if any found)
  → quality-gates                (full suite)
  → present                      (only if quality-gates pass)
```

This chain is **not skippable**. If patterns-compliance or quality-gates block, the
orchestrator does not declare done. It surfaces the failures and waits for fixes.

---

## 6. Progress Tracking

For multi-step chains, the orchestrator maintains a progress ledger:

```
Chain: fullstack <entity>
  [1/10] migration              ✓ done
  [2/10] dto-domain             ✓ done
  [3/10] sqlx-entity (repo)     ✓ done
  [4/10] server-fn (×4)         ✓ done
  [5/10] leptos-page            ... running
  [6/10] leptos-form            - pending
  [7/10] route registration     - pending
  [8/10] mod declarations       - pending
  [9/10] quality-gates          - pending
  [10/10] present               - pending
```

Display this ledger after each step completes. On failure, show which step failed and
leave subsequent steps marked as `- blocked`.

---

## 7. Orchestration Constraints

- **Never skip quality-gates.** Any agent that declares "done" without invoking
  `quality-gates` has violated the lifecycle. The stop-gate hook enforces this at the
  session level, but agents must also drive it explicitly.
- **Never merge steps.** Each numbered step in a chain is a discrete operation. Writing
  migration + DTO as one block defeats traceability and recovery.
- **Shared context is read-only after DIALOGUE.** No step may ask the user additional
  questions after Phase 5 confirmation (EXECUTION is silent). If a step discovers a
  blocker, it halts the chain and returns to Phase 3 for that specific sub-problem.
- **`cargo sqlx prepare` is always in next steps.** Any chain that added `query!` macros
  must include the prepare command. The offline cache drift is a CI failure vector.
