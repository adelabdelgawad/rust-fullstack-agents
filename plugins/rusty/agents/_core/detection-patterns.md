# Detection Patterns — Rust+Leptos+Axum+SQLx

This file documents every detection signal used during Phase 2 (DETECTION) of the agent
lifecycle. All patterns are grep-based or filesystem-based; no external tools required.

---

## 1. Dependency Detection (from Cargo.toml)

### Core stack
```
leptos\s*=               → Leptos present
axum\s*=                 → Axum present
sqlx\s*=                 → SQLx present
apalis\b                 → Background jobs (apalis) present
tower-sessions\s*=       → Session layer present (auth scaffolded)
axum-login\s*=           → axum-login present (auth scaffolded)
tower-http\s*=           → tower-http middleware present
tokio\s*=                → Tokio async runtime
```

Extraction command:
```bash
grep -E 'leptos\s*=|axum\s*=|sqlx\s*=|apalis\b|tower-sessions|axum-login|tower-http' Cargo.toml
```

### Version extraction
```bash
grep -A1 '^\[dependencies\]' Cargo.toml   # flat crate deps
grep -A1 '^\[workspace\.dependencies\]' Cargo.toml  # workspace inherited
```

For workspace members, also check each member's `Cargo.toml`:
```bash
for member in $(cargo metadata --no-deps --format-version 1 | python3 -c \
    "import json,sys; [print(p['manifest_path']) for p in json.load(sys.stdin)['packages']]"); do
  grep -l 'leptos\s*=' "$(dirname "$member")/Cargo.toml" 2>/dev/null
done
```

---

## 2. Layout Detection

### Single-crate vs workspace
```bash
grep -q '^\[workspace\]' Cargo.toml && echo "workspace" || echo "single-crate"
```

If workspace: extract member list:
```bash
grep -A20 '^\[workspace\]' Cargo.toml | grep -oE '"[^"]*"' | tr -d '"'
```

### cargo-leptos config
```bash
grep -q '^\[package\.metadata\.leptos\]' Cargo.toml && echo "cargo-leptos config found"
```

Extract key cargo-leptos fields:
```bash
grep -A40 '^\[package\.metadata\.leptos\]' Cargo.toml | grep -E \
    'output-name|site-addr|style-file|bin-features|lib-features|end2end-cmd|server-fn-prefix'
```

For workspace: look for `[[workspace.metadata.leptos]]` array sections.

### start-axum template indicator
```bash
grep -q '#\[cfg(feature = "ssr")\]' src/main.rs && \
grep -q 'async fn main' src/main.rs && echo "start-axum template confirmed"
```

---

## 3. Feature Gate Detection

```bash
grep -A30 '^\[features\]' Cargo.toml | grep -E '^(ssr|hydrate|default)\s*='
```

Expected shape:
```toml
[features]
ssr = ["leptos/ssr", "axum", "sqlx", ...]
hydrate = ["leptos/hydrate"]
default = []
```

Missing `ssr` or `hydrate` features → warn; cargo-leptos will not build correctly.

---

## 4. Module Structure Detection

```bash
ls src/db/       2>/dev/null && echo "db/ module present"
ls src/domain/   2>/dev/null && echo "domain/ module present"
ls src/app.rs    2>/dev/null || ls src/app/ 2>/dev/null && echo "app module present"
ls src/auth/     2>/dev/null && echo "auth module present"
ls migrations/   2>/dev/null && echo "migrations/ directory present"
ls .sqlx/        2>/dev/null && echo "offline cache (.sqlx/) present"
ls sqlx.toml     2>/dev/null && echo "sqlx.toml (SQLx 0.9 config) present"
```

---

## 5. SQLx Usage Patterns

### Query macro style
```bash
grep -rIn 'sqlx::query!' src/          # compile-time query! macros
grep -rIn 'sqlx::query_as!' src/       # typed compile-time macros
grep -rIn 'sqlx::query_scalar!' src/   # scalar compile-time macros
grep -rIn 'sqlx::query(' src/          # runtime query (dynamic SQL)
grep -rIn 'AssertSqlSafe(' src/        # explicit runtime bypass of static check
```

Style profile: count of compile-time vs runtime. If > 80% compile-time → project follows
offline-cache discipline (good); flag if runtime queries exist in repo functions.

### Generic executor pattern
```bash
grep -rn 'impl.*Executor\|where.*Executor\|E: Executor' src/db/
```

If present → repo functions are generic over `&PgPool` / `&mut Transaction` (preferred).

### Transaction style
```bash
grep -rn 'begin()\|\.transaction(' src/db/
grep -rn 'PgConnection\|PoolConnection' src/db/
```

---

## 6. Server Function + Component Style

### Server fn signatures
```bash
grep -rn '#\[server\]' src/
```

Extract a representative sample (first 5):
```bash
grep -rn -A5 '#\[server\]' src/ | head -50
```

Pattern signals:
- Return type: `Result<T, AppError>` vs `Result<T, ServerFnError>` (project-specific)
- Arg types: check for custom structs (Serialize+Deserialize enforcement)
- Context extraction: `use_context::<PgPool>()` vs `expect_context::<PgPool>()`

### Component vs island ratio
```bash
COMP=$(grep -rn '#\[component\]' src/ | wc -l)
ISLE=$(grep -rn '#\[island\]' src/ | wc -l)
echo "components: $COMP, islands: $ISLE"
```

If islands > 20% of total: project uses islands mode (adjust generation defaults).

### Signal patterns
```bash
grep -rn 'RwSignal::new\|create_rw_signal\|signal()' src/
grep -rn 'Memo::new\|create_memo' src/
```

---

## 7. Error Type Detection

```bash
grep -rn 'enum AppError\|enum DbError\|enum DomainError\|enum ServerError' src/
```

For the primary error enum (likely `AppError`):
```bash
grep -rn -A30 'enum AppError' src/
```

Signals to extract:
- Derives: `thiserror::Error`, `Serialize`, `Deserialize`, `Clone`
- `impl FromServerFnError for AppError` → required for server fn use
- `impl IntoResponse for AppError` → required for plain Axum handlers
- Variants: `NotFound`, `Forbidden`, `Conflict`, `Validation`, `Internal`

---

## 8. Auth Layer Detection

```bash
grep -rn 'AuthUser\|AuthnBackend\|AuthSession' src/
grep -rn 'SessionLayer\|AuthManagerLayerBuilder' src/main.rs 2>/dev/null || \
    grep -rn 'SessionLayer\|AuthManagerLayerBuilder' src/
```

If present: auth is wired. Confirm login/logout server fns exist:
```bash
grep -rn 'fn login\|fn logout\|fn sign_in\|fn sign_out' src/
```

---

## 9. Background Jobs Detection

```bash
grep -rn 'apalis\|WorkerBuilder\|WorkerFactoryBuilder' src/
grep -rn 'apalis_cron\|CronWorker\|Schedule::new' src/
```

If present: check job registration in `main.rs` or `server/mod.rs`.

---

## 10. Migration Detection

```bash
ls migrations/*.sql 2>/dev/null | sort | head -10
```

Migration filename pattern: `^[0-9]{14}_[a-z0-9_]+\.sql$`
```bash
ls migrations/ | grep -vE '^[0-9]{14}_[a-z0-9_]+\.sql$' && echo "WARN: non-standard filenames"
```

Check for destructive DDL markers:
```bash
grep -rn 'DROP TABLE\|DROP COLUMN\|TRUNCATE' migrations/ | \
    grep -v '@destructive' && echo "WARN: unmarked destructive DDL"
```

Next migration timestamp (use for new generation):
```bash
date -u +%Y%m%d%H%M%S
```

---

## 11. CSS / Asset Strategy

```bash
# Tailwind
ls tailwind.config.js tailwind.config.ts 2>/dev/null && echo "Tailwind present"
grep -q 'style-file.*\.css' Cargo.toml && echo "CSS file configured in cargo-leptos"

# Sass/SCSS
ls style/*.scss style/**/*.scss 2>/dev/null && echo "SCSS present"

# None
grep -v 'style-file' Cargo.toml | grep -q 'metadata\.leptos' && echo "no CSS strategy configured"
```

---

## 12. MSRV Detection

```bash
grep 'rust-version' Cargo.toml
ls rust-toolchain.toml rust-toolchain 2>/dev/null
```

Expected: `rust-version = "1.94"` or higher (SQLx 0.9 MSRV).

---

## Detection Output Format

After running all detectors, produce a structured summary:

```
=== Codebase Detection Summary ===
Layout        : single-crate | workspace (members: [...])
Leptos        : 0.8.x
Axum          : 0.8.x
SQLx          : 0.9.x
Features      : ssr=[...], hydrate=[...]
cargo-leptos  : present | missing
start-axum    : confirmed | not detected
AppError      : found at src/error.rs | not found
server fns    : N found
components    : N found, M islands
Offline cache : present | absent
Auth          : tower-sessions + axum-login | absent
Background    : apalis | absent
Migrations    : N files, latest: <timestamp>
CSS           : tailwind | scss | none
MSRV          : 1.94 | <other>
```

Surface all warnings (missing features, non-standard filenames, unmarked DDL) before Phase 3.
