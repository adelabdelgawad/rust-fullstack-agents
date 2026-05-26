---
description: Show detected workspace layout, Leptos/Axum/SQLx versions, active modules, scan cache age, and sqlx offline cache freshness — with suggested next actions.
argument-hint: "(no arguments)"
---

# /rust-fullstack-agents:status

## Purpose
Reads `Cargo.toml`, `Cargo.lock`, `migrations/`, and `.sqlx/` to produce a snapshot of
the current project state without modifying any files.  Status also reads the session
scan cache to report its age and whether a re-scan is recommended.  The output always
ends with a "Suggested next actions" block tailored to detected gaps.

## Usage
`/rust-fullstack-agents:status`

## Subcommands
No subcommands.

## Workflow
1. **Read `Cargo.toml`** — extract `leptos`, `axum`, `sqlx`, `apalis`, `tower-sessions`,
   and `axum-login` versions; detect workspace vs single-crate layout.
2. **Read `migrations/`** — count applied vs pending migrations; check timestamp ordering.
3. **Read `.sqlx/`** — compare last-modified timestamp against the newest `query!` macro
   in source; flag as stale if `.sqlx/` is older than the newest query file.
4. **Detect modules** — check for auth module (`src/auth/` or `AuthUser` struct), jobs
   module (`src/jobs/` or `apalis` dep), websocket module (`src/ws/` or `axum::extract::ws` import).
5. **Read scan cache** — report age; recommend re-scan if older than 30 minutes or if
   structural files changed since last scan.
6. **Detect hooks** — check `.claude/settings.json` for `stop-gate` hook registration.
7. **Emit status report** — structured tables (see format below).
8. **Suggest next actions** — context-aware suggestions based on detected state.

### Status report format
```
Workspace layout : single-crate  |  workspace (N crates)
Rust compiler    : 1.xx.x (rustup active)
leptos           : 0.x.x  (required: >=0.8)  ✓ / ✗
axum             : 0.x.x  (required: >=0.8)  ✓ / ✗
sqlx             : 0.x.x  (required: >=0.9)  ✓ / ✗

Modules          : auth ✓ | jobs ✓ | websocket ✗
Migrations       : 12 applied, 0 pending
SQLx cache       : fresh  |  STALE (newer queries found)
Scan cache       : 4 min ago  |  STALE  |  not yet run
Stop-gate hook   : registered  |  NOT registered

Suggested next actions:
- [ ] Run /rust-fullstack-agents:scaffold module-auth  (auth module not detected)
- [ ] Run /rust-fullstack-agents:gate                  (no gate run recorded this session)
- [ ] Run cargo sqlx prepare                           (SQLx cache is stale)
```

## Examples
```
/rust-fullstack-agents:status
```
Outputs the full status report.  If `leptos = "0.7"` is detected, flags it as below the
`>=0.8` requirement.  If `.sqlx/` is stale, suggests `cargo sqlx prepare` as a next step.

```
/rust-fullstack-agents:status
```
On a freshly scaffolded project with no migrations run yet, outputs:
```
Migrations : 0 applied, 3 pending
```
and suggests `sqlx migrate run` as the first next action.

## Auto-Chain
None — status is a read-only terminal command.
