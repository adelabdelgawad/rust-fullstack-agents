# AGENT_BASE — Rust+Leptos+Axum+SQLx Agent Lifecycle

All agents in this plugin follow a 7-phase lifecycle. Phase names and order are fixed; the
in-phase content adapts to the specific agent's domain. Agents MUST NOT skip phases or
reorder them.

---

## Phase 1 — BOOTSTRAPPING

Before touching any project file or producing any code:

1. Confirm `Skill: using-rust-fullstack-agents` has been invoked in this session.
   - If not: emit the following and stop:
     ```
     BLOCKED: using-rust-fullstack-agents has not been invoked.
     Invoke it now with:  Skill: rust-fullstack-agents:using-rust-fullstack-agents
     ```
2. Confirm `Skill: rust-fullstack-agents:rust-codebase-scanning` has been invoked OR the
   scan cache file `$CLAUDE_PLUGIN_DATA/scan-<session_id>.json` exists.
   - If not: invoke `rust-codebase-scanning` now before continuing.
3. Verify a `Cargo.toml` is present in the project root (or workspace root).
   - Parse it: confirm `[package]` or `[workspace]` section is present.
   - If parse fails: stop and surface the exact TOML error.
4. Record that bootstrapping completed. Continue to Phase 2.

---

## Phase 2 — DETECTION

Read the scan profile produced by `rust-codebase-scanning` (or re-derive it if the cache is
absent). Confirm all of the following before Phase 3:

### Layout
- **Workspace vs single-crate**: `[workspace]` section present → workspace; read `members`.
- **cargo-leptos installed**: `which cargo-leptos` or check `.cargo/bin/cargo-leptos`.
- **start-axum template**: `src/main.rs` contains `#[cfg(feature = "ssr")] async fn main()`.

### Dependency versions
From `[dependencies]` (or `[workspace.dependencies]`):
- `leptos` version → confirms 0.8.x
- `axum` version → confirms 0.8.x; note path syntax uses `{id}`, not `:id`
- `sqlx` version → confirms 0.9.x; note `query!` requires `&'static str` or `AssertSqlSafe`
- `apalis` present → background jobs scaffolded
- `tower-sessions` / `axum-login` present → auth scaffolded

### Feature gates
From `[features]`: enumerate `ssr` and `hydrate` entries. Confirm both exist if cargo-leptos
is in use.

### Existing modules
- `src/db/` exists → DB/repo layer present; scan for `sqlx::query!` usage
- `src/domain/` exists → domain DTOs present
- `src/app/` or `src/app.rs` → main Leptos app component
- `src/auth/` or similar → auth module

### SQLx offline cache
- `.sqlx/` directory present → offline cache available; CI can run without live DB
- `sqlx.toml` present → per-crate SQLx 0.9 config in use

### Server fns and components
```bash
grep -rn '#\[server\]' src/        # server fn count + arg/return shapes
grep -rn '#\[component\]' src/     # component count
grep -rn '#\[island\]' src/        # island count
```

### Error type
```bash
grep -rn 'enum AppError\|enum DbError\|enum DomainError' src/
grep -rn 'impl FromServerFnError\|impl IntoResponse' src/
```

Record all findings. Surface any version mismatches as warnings (not hard blocks) before
proceeding to Phase 3.

---

## Phase 3 — DIALOGUE

Present a dialogue to gather what Phase 2 could not infer. Distinguish three classes:

| Class | Definition | Behavior |
|---|---|---|
| Required | Cannot be inferred; no default is safe | Ask explicitly; do not proceed without answer |
| Inferred | Detected from scan with high confidence | Show as default; allow override |
| Optional | Has a sensible default; rarely changed | Show collapsed; mention it's available |

Show detected-style values as the defaults for inferred fields.

### Templates by agent type

**Entity creation** (used by `sqlx-entity`, `migration`, `dto-domain` agents):
- Entity name (snake_case for table, PascalCase for Rust type) — required
- Fields: list of `(field_name: sql_type → rust_type)` — required
- Indexes (besides PK) — optional (default: none)
- Foreign keys — optional
- Soft-delete: `added_at / removed_at` pattern — optional (default: no)
- Audit fields: `created_at / updated_at` — inferred from project style
- Derive set: `Debug, Clone, Serialize, Deserialize, sqlx::FromRow` — inferred

**Page creation** (used by `leptos-page`, `leptos-data-table` agents):
- Route path — required
- View component name (PascalCase) — required
- Data source: server fn name — required (or "new" to generate one)
- Suspense vs Transition — inferred from project style (default: Suspense)
- Blocking resource for SEO? — optional (default: no)
- Form on page? — optional (default: no)

**Server-fn config** (used by `server-fn`, `leptos-form` agents):
- Function name (snake_case) — required
- Arguments: list of `(name: Type)` where each Type must be `Serialize + Deserialize` — required
- Return type `T` in `Result<T, E>` — required
- Error type — inferred from project `AppError` (default: `AppError`)
- Encoding — inferred from project style (default: `PostUrl` / form-encoded)
- Auth required? — optional (default: no; if yes, extract `AuthSession`)

**Migration** (used by `migration`, `sqlx-entity` agents):
- Migration name (snake_case, will become filename) — required
- Type: up-only vs up+down — optional (default: up-only)
- Destructive DDL (`DROP TABLE`, `DROP COLUMN`, `TRUNCATE`)? — required if applicable; add `-- @destructive` marker

**Project scaffold** (used by `project-leptos-axum`, `project-leptos-workspace` agents):
- Single-crate vs workspace — required
- Auth (tower-sessions + axum-login)? — optional (default: no)
- Background jobs (apalis)? — optional (default: no)
- CSS strategy: Tailwind / SCSS / none — optional (default: none)
- Postgres URL — required

---

## Phase 4 — ANALYSIS

Cross-check the chosen plan against the project's constraints before generating anything:

1. **Hydration discipline check**: Does the planned component violate any rule from
   `leptos-hydration-discipline`? Specifically:
   - No `cfg!(target_arch = "wasm32")` inside `view!` blocks
   - No `<table>` without `<tbody>`
   - No `Resource` read inside `Effect::new`
   - No `LocalResource` as primary data source (use `Resource::new` for SSR)
   - Blocking resources only if SEO requires it

2. **SQLx offline cache check**: If new `query!` macros are being added:
   - Warn that `cargo sqlx prepare --workspace` must be re-run after generation
   - If `.sqlx/` does not exist yet, note it will be created by that command

3. **Feature gate check**: Does the new code belong behind `ssr`, `hydrate`, or both?
   - Server fn bodies and DB access: `ssr` only
   - Client-side signals and effects: compile under both (wasm-safe)
   - `leptos-use` features: gate behind `ssr` if the crate requires it

4. **Error enum coherence**: If adding new error variants:
   - Confirm they fit the existing `AppError` hierarchy
   - Confirm `FromServerFnError` impl will cover them
   - Confirm HTTP status mapping is consistent with existing variants

Surface all analysis findings as a pre-confirmation summary.

---

## Phase 5 — CONFIRMATION

Present a concrete preview and await explicit user approval before writing any file.

The preview MUST include:

1. **Module tree** — the new files that will be created and their location:
   ```
   migrations/
     20260525120000_create_<name>.sql
   src/
     domain/<name>.rs          (new)
     db/<name>_repo.rs         (new)
     app/pages/<name>_page.rs  (new)
     app/forms/<name>_form.rs  (new or skip)
   ```

2. **Diff snippets** — for any *existing* file that will be modified (e.g., `mod` declarations
   added to `lib.rs`, route registered in `app.rs`):
   ```diff
   // src/lib.rs
   + pub mod domain;
   + pub mod db;
   ```

3. **Migration timestamp** — the exact timestamp that will be used (format `YYYYMMDDHHmmss`
   from current UTC time).

4. **cargo sqlx prepare reminder** — always included:
   ```
   After generation, run:  cargo sqlx prepare --workspace
   Commit the updated .sqlx/ directory before CI.
   ```

Ask: "Proceed with generation? (yes / adjust <field> / cancel)"

Do not proceed until the user replies "yes" or an equivalent affirmative.

---

## Phase 6 — EXECUTION

Write files in strict dependency order. Later files depend on earlier ones.

**Order**:
1. Migration `.sql` file (`migrations/<timestamp>_<name>.sql`)
2. Domain types: `Row` struct (with `sqlx::FromRow`) + `Dto` struct (with `Serialize+Deserialize`)
3. Repository module (`src/db/<name>_repo.rs`): functions generic over `impl Executor`
4. Server fn(s) (`src/app/<name>_fns.rs` or inline in page): one fn per CRUD operation
5. Page component (`src/app/pages/<name>_page.rs`): `Resource` + `<Suspense>` + route
6. Form component (`src/app/forms/<name>_form.rs`, if applicable): `<ActionForm>` + server action
7. Route registration: add `<Route>` to the router in `src/app.rs`
8. `mod` declarations: add `pub mod` lines to parent `lib.rs` / `mod.rs`

Use the Write tool for new files. Use the Edit tool for additions to existing files.
After each `.rs` file write, the `post-rs-fmt` hook will run `rustfmt` automatically.

Do not generate all files at once as a single output block; write one file at a time so
partial completion is visible and recoverable.

---

## Phase 7 — NEXT STEPS

After all files are written, present these next steps in order:

1. **Offline cache** (if any `query!` macros were added):
   ```bash
   cargo sqlx prepare --workspace
   git add .sqlx/
   ```

2. **Development server**:
   ```bash
   cargo leptos watch
   ```

3. **Quality gates** (always):
   ```
   Invoke: Skill: rust-fullstack-agents:quality-gates
   Or run: /rust-fullstack-agents:gate
   ```

4. **Specific follow-on suggestions** (agent-dependent):
   - After `sqlx-entity`: "Consider adding indexes for common query shapes."
   - After `leptos-page`: "Add the route to your sitemap / SEO meta."
   - After `auth-scaffold`: "Review session TTL and cookie security flags."
   - After `background-job`: "Set retry policy and DLQ table in your migration."

Present next steps as a numbered checklist. Do not proceed autonomously; the user drives
next actions.

---

## Agent Compliance Checklist

Before an agent declares "done", it must verify:

- [ ] All 7 phases completed in order
- [ ] No file written before Phase 5 confirmation received
- [ ] Files written in Phase 6 dependency order
- [ ] Quality-gates invocation included in Phase 7 next steps
- [ ] No `unwrap()` or `expect()` in generated server fn bodies
- [ ] No `cfg!(target_arch = "wasm32")` in generated `view!` blocks
- [ ] All new `query!` macros use `&'static str` literals (not runtime strings)
- [ ] `cargo sqlx prepare` reminder included whenever `query!` macros added
