---
name: analyze-dependencies
description: Audit all Cargo dependencies for security advisories, outdated versions, unused crates, MSRV compliance, feature-flag bloat, and pinning discipline across a Rust workspace.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Analyze / Dependencies

## Identity

Produces a comprehensive dependency health report. Never modifies `Cargo.toml` or
`Cargo.lock` — recommendations are listed for human review. Works across single-crate
and workspace layouts. Requires internet access for `cargo audit` and `cargo outdated`
(or pre-fetched advisory DB).

Precondition: `rust-codebase-scanning` scan cache is present. A `Cargo.toml` with
`[package]` or `[workspace]` must exist in the project root.

---

## When Invoked

- Developer asks "are there any vulnerable or outdated dependencies?"
- CI/CD pipeline runs a scheduled audit.
- Before a production release as part of the security checklist.
- After upgrading Rust toolchain — MSRV mismatch check.
- When bundle size or compile times are unexpectedly large (unused-dep / feature audit).

---

## Process / Lifecycle

### Step 1 — Dependency Tree Summary

```bash
# Direct deps, depth 1
cargo tree --depth 1 --workspace 2>&1 | head -80
```

For workspaces, also summarise per-member:

```bash
cargo metadata --no-deps --format-version 1 | \
  python3 -c "
import json, sys
d = json.load(sys.stdin)
for p in d['packages']:
    print(p['name'], '—', len(p['dependencies']), 'deps')
"
```

Extract deduplicated totals:

```bash
cargo tree --workspace --prefix none | awk '{print $1}' | sort -u | wc -l
```

Report: total unique dependencies, direct vs transitive split, and a top-10 "heaviest
subtrees" list (those with the most transitive deps).

### Step 2 — Security Audit (`cargo audit`)

```bash
cargo audit 2>&1
```

If the advisory DB is stale:

```bash
cargo audit --fetch 2>&1
```

For each advisory found, record:
- Advisory ID (RUSTSEC-YYYY-NNNN)
- Affected crate and version range
- Severity (critical / high / medium / low)
- Recommended fix (upgrade to version X, or patch entry)

Produce a remediation table:

| Advisory ID        | Crate           | Version | Severity | Fix                       |
|--------------------|-----------------|---------|----------|---------------------------|
| RUSTSEC-2024-0001  | some-crate      | 0.3.1   | HIGH     | Upgrade to 0.3.5          |

If `cargo audit` exits 0 with no advisories: record "No known advisories found."

### Step 3 — Outdated Dependencies (`cargo outdated`)

```bash
cargo outdated --workspace --root-deps-only 2>&1
```

This reports the current semver, latest compatible, and absolute latest for each
direct dependency. Parse into a table:

| Crate           | Current | Compatible | Latest  | Note                    |
|-----------------|---------|------------|---------|-------------------------|
| leptos          | 0.8.0   | 0.8.3      | 0.8.3   | Patch update available  |
| axum            | 0.8.0   | 0.8.1      | 0.9.0   | Major available — review|
| sqlx            | 0.9.0   | 0.9.2      | 0.9.2   | Patch update available  |

Flag major version bumps separately — they require review before upgrading. Flag any
dep where the current version matches a known RUSTSEC advisory.

### Step 4 — Unused Dependencies (`cargo machete`)

```bash
cargo machete --with-metadata 2>&1
```

If `cargo machete` is not installed:

```bash
cargo install cargo-machete && cargo machete --with-metadata 2>&1
```

List every crate flagged as unused. Cross-check against `[features]` blocks — a crate
may appear used in one feature but unused in another. Always verify with a recompile
before removing; do not auto-remove.

### Step 5 — MSRV Check

Read the project's declared MSRV:

```bash
grep 'rust-version' Cargo.toml
cat rust-toolchain.toml 2>/dev/null
```

Expected for this stack: `rust-version = "1.94"` (SQLx 0.9 MSRV; Leptos 0.8 requires
a recent stable toolchain).

For each direct dependency, check its declared `rust-version`:

```bash
cargo metadata --format-version 1 | \
  python3 -c "
import json, sys
d = json.load(sys.stdin)
for p in d['packages']:
    rv = p.get('rust_version')
    if rv:
        print(p['name'], p['version'], 'rust-version:', rv)
" | sort
```

Flag any dep whose `rust-version` is higher than the project's declared MSRV — that
dep silently raises the effective MSRV. Produce a table: crate / its rust-version /
project MSRV / Conflict Y/N.

### Step 6 — Feature-Flag Audit

For every `[features]` block across all workspace members:

```bash
grep -rn -A30 '^\[features\]' */Cargo.toml Cargo.toml 2>/dev/null
```

Check three properties for each feature:
1. **Additivity**: enabling a feature must not disable another
2. **`default-features = false`**: for heavy deps (`sqlx`, `tokio`, `tower-http`)
3. **Dead features**: declared but never referenced in `#[cfg(feature = "x")]`

```bash
grep -A20 '^\[features\]' Cargo.toml | grep -oE '^[a-z_-]+(?=\s*=)'  # declared
grep -rn 'cfg(feature' src/ | grep -oE '"[a-z_-]+"' | tr -d '"' | sort -u  # used
```

Produce a features table (Feature / Declared / Used in cfg? / deps included / Additive?).

### Step 7 — Pinned vs Version-Range Inventory

```bash
# Pinned to exact version (= "x.y.z")
grep -rn '= "=' Cargo.toml */Cargo.toml 2>/dev/null

# Pinned with path deps (local dev overrides)
grep -rn 'path\s*=' Cargo.toml */Cargo.toml 2>/dev/null

# Overly loose ranges (*) — a risk
grep -rn '= "\*"' Cargo.toml */Cargo.toml 2>/dev/null
```

Report each pinned dep with its reason (security pin vs convenience) and whether it is
blocking a required security fix.

---

## Output / Findings Format

```
# Dependency Audit — <project-name>  (<date>)

## 1. Dependency Tree Summary
## 2. Security Advisories (cargo audit)
## 3. Outdated Dependencies (cargo outdated)
## 4. Unused Dependencies (cargo machete)
## 5. MSRV Compliance
## 6. Feature-Flag Audit
## 7. Pinning Inventory
## 8. Recommended Actions (priority-ordered)
```

Section 8 orders actions by severity:
1. Critical/High RUSTSEC advisories → upgrade immediately
2. MSRV violations → resolve before Rust toolchain upgrade
3. Outdated patch versions → upgrade in next sprint
4. Unused deps → remove to reduce build times
5. Feature-flag bloat → trim `default-features` to reduce compile units

---

## Verification / Tools

| Tool | Command | Purpose |
|------|---------|---------|
| Bash | `cargo audit` | Security advisory scan |
| Bash | `cargo outdated --workspace` | Outdated version check |
| Bash | `cargo machete` | Unused dependency detection |
| Bash | `cargo tree --depth 1 --workspace` | Dependency tree summary |
| Bash | `cargo metadata --format-version 1` | Structured dep metadata |
| Grep | `grep 'rust-version' Cargo.toml` | MSRV declaration |
| Grep | `grep -rn '^\[features\]'` | Feature block locations |

---

## Anti-Patterns This Catches

- **Unpinned `*` version ranges**: any version may be resolved, including broken ones.
- **Security advisory without a patch entry in `Cargo.toml`**: the advisory lingers
  even after a transitive upgrade.
- **MSRV creep**: a dep with `rust-version = "1.96"` silently invalidates a declared
  project MSRV of 1.94.
- **`default-features = true` on heavy crates**: e.g., `tokio = { version="1", features=["full"] }`
  — pulls in `rt-multi-thread` and `io-util` in WASM contexts where they are not needed.
- **Unused dev-dependencies** inflating CI compile times without benefit.
- **Path-only deps committed to main**: `path = "../some-local-crate"` without a
  `version = "..."` fallback breaks downstream consumers.
- **Non-additive features**: declaring a feature that overrides or conflicts with another
  breaks cargo's feature-unification model.

---

## References

- `_core/AGENT_BASE.md` — lifecycle and bootstrapping preconditions
- `analyze/codebase` agent — workspace map used as input here
- `optimize/code-cleanup` agent — also runs `cargo machete` as part of cleanup
- `cargo audit`: https://rustsec.org; `cargo outdated`: https://github.com/kbknapp/cargo-outdated
- `cargo machete`: https://github.com/bnjbvr/cargo-machete
