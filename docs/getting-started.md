# getting-started.md

Step-by-step guide for installing `rusty` and generating your first
production-ready Rust+Leptos+Axum+SQLx code.  See [commands.md](./commands.md) for
complete command reference and [skills.md](./skills.md) for skill details.

---

## 1. Install

### Add the plugin to Claude Code

```bash
/plugin marketplace add https://github.com/adelabdelgawad/fullstack-agents
/plugin install rusty
```

The plugin installs its 29 skills, 35 agents, and 9 commands into your Claude Code session.
The stop-gate hook that enforces quality-gates before every stop event is registered
automatically by the install script.

### Verify installation

```
/rusty:status
```

Expected output includes:
```
rusty  : v3.0.0  ✓
Stop-gate hook         : registered  ✓
Scan cache             : not yet run
```

---

## 2. Prerequisites

| Requirement | Version | Install |
|---|---|---|
| Rust (stable) | >= 1.94 | `rustup update stable` |
| cargo-leptos | >= 0.3 | `cargo install cargo-leptos` |
| sqlx-cli (optional) | any | `cargo install sqlx-cli --no-default-features --features postgres` |
| PostgreSQL | >= 14 | Docker Compose available (see below) |

### Quick Postgres via Docker

If you don't have a local Postgres, scaffold the Docker infrastructure first:

```
/rusty:scaffold docker
docker-compose up -d postgres
```

Set `DATABASE_URL` in your `.env`:
```
DATABASE_URL=postgres://postgres:password@localhost:5432/myapp_dev
```

---

## 3. Detect or scaffold

### Existing project
Run status to detect your project layout:
```
/rusty:status
```

Then run the codebase scan to initialize the session cache before generating any code:
```
/rusty:analyze scanning
```

### New project
```
/rusty:scaffold project my_app
```

The scaffold dialogue will ask:
- Project name and database name
- Whether to include auth (tower-sessions + axum-login)
- Whether to include background jobs (apalis)
- Whether to generate Docker Compose infrastructure

After scaffolding, follow the printed next steps:
```bash
cd my_app
cp .env.example .env        # fill in DATABASE_URL
sqlx migrate run            # apply initial migrations
cargo leptos watch          # start dev server
```

---

## 4. Generate your first entity

```
/rusty:generate entity product
```

The `sqlx-entity` agent will ask:
- Field list (name, SQL type, nullable, default)
- Whether to include soft delete (`deleted_at`)
- Whether to include audit fields (`created_at`, `updated_at`)
- Server-fn encoding (detected from existing code if scan ran)

It then runs the full 10-step chain and outputs:
```
[1/10] migration      ✓  migrations/20260525120000_create_products.sql
[2/10] dto-domain     ✓  src/domain/product.rs
[3/10] sqlx-entity    ✓  src/db/product_repo.rs
[4/10] server-fn ×4   ✓  src/app/product_fns.rs
[5/10] leptos-page    ✓  src/app/pages/products_page.rs
...
[9/10] quality-gates  ✓  GATE PASSED
[10/10] present       ✓  Next: cargo sqlx prepare
```

---

## 5. Run the gate

Before every commit or PR:

```
/rusty:gate
```

The gate runs all 10 steps and outputs `GATE PASSED` or `GATE BLOCKED` with exact fix
commands.  The stop-gate hook also fires automatically when Claude Code's session ends.

---

## Common Workflows

### Add a read-only page

```
/rusty:generate page products
```

Generates `src/app/pages/products_page.rs` with a `Resource`-backed list view,
`<Suspense>` wrapper, and route registration in `src/app.rs`.

### Add a form

```
/rusty:generate form product
```

Generates `src/app/forms/product_form.rs` with `<ActionForm>`, `ServerAction`, and a
`create_product` server fn.  Wires into the products page.

### Add a background job

```
/rusty:generate job send_invoice_email
```

Generates the `SendInvoiceEmail` job struct, `apalis` worker registration, and an example
cron schedule.  If the jobs module is not yet present, suggests running
`/rusty:scaffold module-jobs` first.

### Add auth

```
/rusty:generate auth
```

Or, if adding auth as a full module:

```
/rusty:scaffold module-auth
```

Both wire `tower-sessions` PostgreSQL store, `axum-login` backend, `AuthUser` model,
and login/logout server fns.

---

## Troubleshooting

### Hook blocking on every stop

The stop-gate hook runs `quality-gates` before Claude Code exits.  If it blocks, run:

```
/rusty:gate
```

Fix the listed failures, then stop normally.  Do not disable the hook — it prevents
committing broken code.

### "Scan cache not found" warning

The codebase scan must run before the first generation of a session.  Run:

```
/rusty:analyze scanning
```

Then retry your generate command.

### SQLx offline failures

`cargo sqlx prepare --check` failing means `.sqlx/` is stale.  Run:

```bash
cargo sqlx prepare
git add .sqlx/
```

Then re-run `/rusty:gate`.

### `DATABASE_URL` not set for sqlx prepare

`cargo sqlx prepare` requires a live database.  Set `DATABASE_URL` in your shell or
`.env`:

```bash
export DATABASE_URL=postgres://postgres:password@localhost:5432/myapp_dev
cargo sqlx prepare
```

### `leptos` version below `>=0.8`

`/rusty:status` will flag this.  Update `Cargo.toml`:

```toml
leptos = { version = "0.8", features = ["ssr"] }
```

Then run `cargo update` and `/rusty:gate` to verify compatibility.
