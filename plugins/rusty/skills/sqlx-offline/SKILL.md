---
name: sqlx-offline
description: Set up and maintain SQLx offline mode — cargo sqlx prepare workflow, .sqlx/ cache commit discipline, CI staleness checks, Docker offline builds, sqlx.toml per-crate config, and correct 0.9 Cargo feature splits. Auto-triggers when configuring offline builds, CI pipelines, or Cargo.toml features for SQLx.
---

# SQLx Offline

## When to Use

Invoke before:
- Setting up a CI pipeline that builds without a live database.
- Writing a Dockerfile that compiles a SQLx project.
- Adding or changing `sqlx::query*!` macros and needing to refresh the cache.
- Configuring `sqlx.toml` for per-crate database URL or custom type overrides.
- Writing the `[dependencies]` sqlx entry in `Cargo.toml` for a new project.

## Core Patterns

### Pattern 1 — Canonical Cargo.toml Entry (SQLx 0.9)

In 0.9, combined runtime+TLS features are **removed**. Split into `runtime-*` + `tls-*`.

```toml
# Cargo.toml
[dependencies]
sqlx = { version = "0.9", default-features = false, features = [
    "runtime-tokio",               # async runtime (Tokio)
    "tls-rustls-ring-webpki",      # TLS via rustls + ring + webpki roots (pure Rust)
    "postgres",                    # Postgres driver
    "macros",                      # query!, query_as!, etc.
    "migrate",                     # sqlx::migrate!() + sqlx-cli
    "uuid",                        # uuid::Uuid ↔ UUID
    "chrono",                      # chrono::DateTime ↔ TIMESTAMPTZ
    "json",                        # serde_json::Value / Json<T> ↔ JSONB
    "rust_decimal",                # Decimal ↔ NUMERIC
] }
```

TLS options (pick exactly one):

| Feature | Backend | Notes |
|---|---|---|
| `tls-rustls-ring-webpki` | rustls + ring + webpki | Pure Rust, recommended |
| `tls-rustls-aws-lc-rs-webpki` | rustls + aws-lc-rs | FIPS-capable |
| `tls-native-tls` | OS TLS (OpenSSL/Schannel) | Required on some enterprise environments |
| `tls-none` | No TLS | Local dev only; never production |

### Pattern 2 — Generating the .sqlx/ Cache

Run against a live database that matches your migrations:

```bash
# Workspace-wide (recommended — handles all crates in [workspace])
cargo sqlx prepare --workspace

# Single crate
cargo sqlx prepare
```

This writes `.sqlx/query-*.json` files — one per `query*!` macro invocation.
**Commit `.sqlx/` to version control.**

```bash
git add .sqlx/
git commit -m "chore: refresh sqlx query cache"
```

When to re-run `prepare`:
- Any `query*!` macro is added, modified, or removed.
- A migration changes a column type, renames a column, or adds/drops a column used in a query.
- The SQLx version is upgraded.

### Pattern 3 — CI Staleness Check

```bash
# In CI — fails if any query cache file is stale (queries changed since last prepare)
cargo sqlx prepare --check --workspace
```

Add to CI pipeline before `cargo build` / `cargo test`:

```yaml
# .github/workflows/ci.yml (example)
- name: Check SQLx offline cache
  run: cargo sqlx prepare --check --workspace
  env:
    DATABASE_URL: ${{ secrets.DATABASE_URL }}
    # Or use a service container for the DB
```

If `sqlx-cli` is not installed, skip with a warning (do not fail CI for missing tool):

```bash
if command -v sqlx &>/dev/null; then
    cargo sqlx prepare --check --workspace
else
    echo "WARN: sqlx-cli not installed — skipping offline cache check"
fi
```

### Pattern 4 — Docker Offline Build

Set `SQLX_OFFLINE=true` to force the compiler to use `.sqlx/` cache instead of connecting:

```dockerfile
# Dockerfile
FROM rust:1.78 AS builder

WORKDIR /app
COPY . .

ENV SQLX_OFFLINE=true

RUN cargo build --release

FROM debian:bookworm-slim
COPY --from=builder /app/target/release/myapp /usr/local/bin/myapp
CMD ["myapp"]
```

The `.sqlx/` directory must be present and up to date for the offline build to succeed.
Never set `SQLX_OFFLINE=true` in the dev or test environment — it prevents detecting stale caches.

### Pattern 5 — sqlx.toml Per-Crate Config (0.9 New)

`sqlx.toml` is a new 0.9 feature (enabled by default in `sqlx-cli`). Placed at the crate root,
it allows per-crate customization without environment variables.

```toml
# sqlx.toml (at crate root)
[database]
# Override the env var name used to find the database URL
url-var = "MY_APP_DATABASE_URL"  # default: DATABASE_URL

[migrations]
# Custom migrations table name (default: _sqlx_migrations)
table-name = "schema_migrations"
# Custom migrations directory (default: ./migrations)
dir = "db/migrations"

[query]
# Override cache directory (default: .sqlx/)
dir = ".sqlx-cache/"
```

Workspace-level `sqlx.toml` at the workspace root applies as the default for all members.
Per-crate `sqlx.toml` overrides the workspace default for that crate.

### Pattern 6 — Installing sqlx-cli

```bash
# With postgres support only (smaller binary)
cargo install sqlx-cli --no-default-features --features postgres,rustls

# With all databases
cargo install sqlx-cli

# Verify installation
sqlx --version
```

### Pattern 7 — Offline Dev Workflow

```bash
# 1. Start local Postgres (Docker or native)
docker run --rm -d -p 5432:5432 -e POSTGRES_PASSWORD=postgres --name dev-db postgres:16-alpine

# 2. Run migrations
sqlx migrate run --database-url "postgres://postgres:postgres@localhost/myapp"

# 3. Prepare cache
cargo sqlx prepare --workspace

# 4. Commit cache
git add .sqlx/ && git commit -m "chore: refresh sqlx cache"

# 5. All subsequent builds in CI/Docker use SQLX_OFFLINE=true
```

## Anti-Patterns to Block

- Using removed combined runtime+TLS feature `runtime-tokio-native-tls` or
  `runtime-tokio-rustls` in 0.9 → these are gone; split into `runtime-tokio` + `tls-*`.
- Not committing `.sqlx/` to version control → CI breaks for every developer without a live DB.
- Setting `SQLX_OFFLINE=true` in development → masks stale cache; run `prepare --check`
  locally to catch drift early.
- Running `cargo sqlx prepare --check` in CI without `DATABASE_URL` set →
  `--check` does not connect to the DB (it only validates the cache); `DATABASE_URL` is
  only needed for `prepare` (without `--check`).
- Forgetting to re-run `prepare` after a migration changes a column used in a `query!` macro →
  compile-time types go stale; CI `--check` catches this.
- Multiple TLS features enabled simultaneously → causes compile errors; pick exactly one.
- `.sqlx/` directory in `.gitignore` → cache missing in CI; remove from gitignore.

## Verification Hooks

```bash
# Detect removed combined runtime+TLS features (0.9 breaking)
grep -rn 'runtime-tokio-native-tls\|runtime-tokio-rustls\b\|runtime-actix\b' Cargo.toml

# Confirm .sqlx/ cache exists and is non-empty
[ -d .sqlx ] && ls .sqlx/*.json 2>/dev/null | wc -l || echo "ERROR: .sqlx/ cache missing"

# Confirm .sqlx/ is tracked by git (not gitignored)
git ls-files .sqlx/ | head -3

# Check for .sqlx/ in .gitignore
grep -n '\.sqlx' .gitignore 2>/dev/null && echo "WARN: .sqlx/ appears in .gitignore"

# Detect multiple TLS features
grep -A20 '"sqlx"' Cargo.toml | grep -c 'tls-' | xargs -I{} test {} -le 1 || echo "WARN: multiple TLS features"

# Run staleness check (requires sqlx-cli and live DB or offline check)
command -v sqlx &>/dev/null && cargo sqlx prepare --check --workspace || echo "WARN: sqlx-cli not installed"
```

## References

- https://docs.rs/sqlx/latest/sqlx/ (SQLx 0.9 release notes)
- https://github.com/launchbadge/sqlx/blob/main/CHANGELOG.md (0.9 breaking: feature splits, sqlx.toml)
- https://github.com/launchbadge/sqlx/blob/main/sqlx-cli/README.md
- https://github.com/launchbadge/sqlx/blob/main/sqlx.toml (sqlx.toml schema reference)
