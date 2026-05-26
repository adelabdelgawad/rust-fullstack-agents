# commands.md

All 9 slash commands exposed by `rusty`.  Each command maps to one or more
agents or skills.  See [agents.md](./agents.md) for agent details and [skills.md](./skills.md)
for skill details.

---

## Command Overview

| Command | Purpose | Has subcommands |
|---|---|---|
| `/rusty:generate` | Generate a code artifact or full stack layer | Yes (12) |
| `/rusty:scaffold` | Scaffold a new project or module | Yes (6) |
| `/rusty:review` | Review code for quality/security/performance/patterns/hydration | Yes (5) |
| `/rusty:analyze` | Analyze codebase, architecture, dependencies, or patterns | Yes (5) |
| `/rusty:debug` | Debug errors, logs, performance, or hydration | Yes (6) |
| `/rusty:optimize` | Optimize performance, queries, WASM, cleanup, or refactor | Yes (5) |
| `/rusty:validate` | Validate entity/server-fn-arch/hydration/quality-gates spec | Mixed |
| `/rusty:gate` | Run the full quality-gates suite | No |
| `/rusty:status` | Show project state and suggested next actions | No |

---

## /rusty:generate

**Purpose:** Generate a single artifact or the entire stack layer for a domain entity.

**Usage:** `/rusty:generate [<subcommand>] [<name>]`

| Subcommand | Agent | Description |
|---|---|---|
| `entity` | `agents/generate/sqlx-entity` | Migration + Row/Dto + repo + server fns |
| `page` | `agents/generate/leptos-page` | Route + view + `Resource` |
| `data-table` | `agents/generate/leptos-data-table` | Table page tree |
| `form` | `agents/generate/leptos-form` | `<ActionForm>` + server fn |
| `server-fn` | `agents/generate/server-fn` | Bare `#[server]` fn |
| `axum-handler` | `agents/generate/axum-handler` | Axum handler |
| `migration` | `agents/generate/migration` | Timestamped SQL migration |
| `job` | `agents/generate/background-job` | Apalis job + cron |
| `websocket` | `agents/generate/websocket` | Axum WS endpoint |
| `auth` | `agents/generate/auth-scaffold` | tower-sessions + axum-login |
| `docker-service` | `agents/generate/docker-service` | Docker Compose service block |
| `fullstack` | `agents/_core/orchestration` | 10-step chain: all layers for one entity |

**Examples:**
```
/rusty:generate entity product
/rusty:generate page products
/rusty:generate fullstack invoice
```

**Auto-chain:** `review/patterns-compliance` → (fix) → `quality-gates` → present.

---

## /rusty:scaffold

**Purpose:** Create a new project skeleton or add a first-class module.

**Usage:** `/rusty:scaffold [<subcommand>] [<name>]`

| Subcommand | Agent | Description |
|---|---|---|
| `project` | `agents/scaffold/project-leptos-axum` | Single-crate `start-axum` project |
| `workspace` | `agents/scaffold/project-leptos-workspace` | Multi-crate Cargo workspace |
| `module-domain` | `agents/scaffold/module-domain` | Domain module: Row + Dto + repo + error |
| `module-auth` | `agents/scaffold/module-auth` | Auth module: sessions + login |
| `module-jobs` | `agents/scaffold/module-background-jobs` | Background jobs module |
| `docker` | `agents/scaffold/docker-infrastructure` | Docker Compose infrastructure |

**Examples:**
```
/rusty:scaffold project my_app
/rusty:scaffold module-auth
```

**Auto-chain:** `review/patterns-compliance` → `quality-gates` → present.

---

## /rusty:review

**Purpose:** Read-only code review on one dimension.

**Usage:** `/rusty:review [<subcommand>]`

| Subcommand | Agent |
|---|---|
| `quality` | `agents/review/code-quality` |
| `security` | `agents/review/security` |
| `performance` | `agents/review/performance` |
| `patterns` | `agents/review/patterns-compliance` |
| `hydration` | `agents/review/hydration` |

**Examples:**
```
/rusty:review patterns
/rusty:review security
```

**Auto-chain:** None — terminal read-only command.

---

## /rusty:analyze

**Purpose:** Read-only codebase analysis and inventory.

**Usage:** `/rusty:analyze [<subcommand>]`

| Subcommand | Routes to |
|---|---|
| `codebase` | `agents/analyze/codebase` |
| `architecture` | `agents/analyze/architecture` |
| `dependencies` | `agents/analyze/dependencies` |
| `patterns` | `agents/analyze/patterns` |
| `scanning` | `rust-codebase-scanning` skill |

**Examples:**
```
/rusty:analyze codebase
/rusty:analyze scanning
```

**Auto-chain:** None.  `codebase` and `scanning` refresh the session scan cache.

---

## /rusty:debug

**Purpose:** Root-cause-first debugging.  REPRODUCE → INVESTIGATE before any fix.

**Usage:** `/rusty:debug [<subcommand>]`

| Subcommand | Routes to |
|---|---|
| `error` | `agents/debug/error-diagnosis` |
| `compile` | `batch-error-resolution` skill |
| `logs` | `agents/debug/log-analysis` |
| `performance` | `agents/debug/performance-profiling` |
| `hydration` | `agents/debug/hydration-mismatch` |
| `batch` | `batch-error-resolution` skill (alias for `compile`) |

**Examples:**
```
/rusty:debug compile
/rusty:debug hydration
```

**Auto-chain:** If a fix modifies source files, `/rusty:gate` fires automatically.

---

## /rusty:optimize

**Purpose:** Targeted code improvements on a specific axis.

**Usage:** `/rusty:optimize [<subcommand>]`

| Subcommand | Agent |
|---|---|
| `performance` | `agents/optimize/performance` |
| `queries` | `agents/optimize/query-optimization` |
| `wasm` | `agents/optimize/wasm-bundle` |
| `cleanup` | `agents/optimize/code-cleanup` |
| `refactor` | `agents/optimize/refactoring` |

**Examples:**
```
/rusty:optimize queries
/rusty:optimize wasm
```

**Auto-chain:** `review/patterns-compliance` → `quality-gates` → present.

---

## /rusty:validate

**Purpose:** Architectural conformance audit.  Read-only.

**Usage:** `/rusty:validate <entity-name> | server-fn-arch | hydration | quality-gates`

| Argument | Routes to | Description |
|---|---|---|
| `<entity-name>` | `agents/review/patterns-compliance` | Check one entity for all architecture rules |
| `server-fn-arch` | `agents/review/patterns-compliance` | Audit all `#[server]` fns for structural conformance |
| `hydration` | `agents/review/hydration` | Run hydration review agent |
| `quality-gates` | `quality-gates` skill (audit mode) | Audit the gate configuration, not execute it |

**Examples:**
```
/rusty:validate product
/rusty:validate server-fn-arch
/rusty:validate quality-gates
```

**Auto-chain:** None — terminal read-only command.

---

## /rusty:gate

**Purpose:** Execute the full 10-step quality-gates suite.  Required before every commit or PR.

**Usage:** `/rusty:gate`

**Steps:**
1. `cargo fmt --all -- --check`
2. `cargo clippy --features ssr -- -D warnings`
3. `cargo clippy --features hydrate -- -D warnings`
4. `cargo check --all-targets`
5. `cargo sqlx prepare --check`
6. Migration lint (timestamp uniqueness, UP/DOWN presence)
7. Hydration lint (`leptos-hydration-discipline` skill)
8. Patterns review (`review/patterns-compliance` agent)
9. `cargo audit`
10. Summary table; `GATE PASSED` or `GATE BLOCKED` with exact fix commands

Set `RUSTFA_FULL_GATE=1` to collect all failures in one pass.

**Auto-chain:** None — gate is the terminal verification step.

---

## /rusty:status

**Purpose:** Read-only snapshot of the current project state with suggested next actions.

**Usage:** `/rusty:status`

Detects: workspace layout, Leptos/Axum/SQLx versions, auth/jobs/websocket modules,
migration status, SQLx offline cache freshness, scan cache age, and stop-gate hook
registration.

**Auto-chain:** None — terminal read-only command.
