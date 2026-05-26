---
name: optimize-code-cleanup
description: Systematically clean a Leptos 0.8 + Axum 0.8 + SQLx 0.9 codebase using cargo-clippy auto-fix, cargo-machete, dead feature arm removal, commented-code deletion, wildcard import expansion, and unused re-export pruning.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Optimize / Code Cleanup

## Identity

Applies mechanical, low-risk code quality improvements that reduce noise, improve
readability, and shrink compile times. All changes are either fully automated
(clippy --fix) or follow a strict detect-then-confirm workflow. Does not touch
application logic. Safe to run on any branch before a code review or merge.

Precondition: `rust-codebase-scanning` cache is present. A clean `git status` is
recommended before running so changes can be reviewed independently.

---

## When Invoked

- Pre-PR cleanup pass or after significant feature work.
- `cargo clippy` CI check is failing.
- Bundle size increase after adding deps — `cargo machete` needed.
- Code review flags excessive imports, dead code, or commented blocks.

---

## Process / Lifecycle

### Step 1 — Git State Check

Before making any automated changes, confirm the working tree is clean or stash changes:

```bash
git status --short
```

If there are uncommitted changes, warn: "Recommend committing or stashing before
cleanup so diffs are attributable." Do not block — document the warning.

### Step 2 — cargo clippy --fix

Run clippy with auto-fix enabled:

```bash
# Fix all targets (lib, bins, tests, examples)
cargo clippy --fix --allow-dirty --allow-staged --all-targets --features ssr \
  -- -D warnings 2>&1 | tee /tmp/clippy_ssr.txt

# Also fix for WASM target
cargo clippy --fix --allow-dirty --allow-staged --all-targets \
  --features hydrate --target wasm32-unknown-unknown \
  -- -D warnings 2>&1 | tee /tmp/clippy_wasm.txt
```

Review what was auto-fixed:

```bash
git diff --stat
```

Common clippy fixes applied:
- `if let Some(x) = opt` over `match opt { Some(x) => ..., None => {} }`
- Redundant closures: `|x| f(x)` → `f`
- `needless_return`: explicit `return expr;` at end of fn → `expr`
- `unwrap_or_default()` over `unwrap_or_else(|| Default::default())`
- `clone_on_copy`: `.clone()` on `Copy` types (removes unnecessary call)
- `map_unwrap_or` / `unwrap_or_else` patterns
- `bool_comparison`: `x == true` → `x`

After auto-fix, check for remaining warnings that require manual attention:

```bash
cargo clippy --all-targets --features ssr -- -D warnings 2>&1 | grep 'warning:' | head -20
```

Address each remaining warning by category (see Step 6 for manual fixes).

### Step 3 — cargo machete (Unused Dependencies)

```bash
cargo machete --with-metadata 2>&1
```

For each flagged dep: verify with `grep -rn <crate> src/ benches/ tests/` before
removing. Use Edit to remove the dep line from `Cargo.toml`; verify with
`cargo check --features ssr`. Record each removal in the cleanup report.

### Step 4 — Dead Feature Arms

Find `#[cfg(feature = "x")]` guards for features that no longer exist in `[features]`:

```bash
# Declared features
DECLARED=$(grep -A30 '^\[features\]' Cargo.toml | grep -oE '^[a-z_-]+(?=\s*=)' | sort)
# Referenced in cfg()
USED=$(grep -rn 'cfg(feature' src/ | grep -oE '"[a-z_-]+"' | tr -d '"' | sort -u)
comm -13 <(echo "$DECLARED") <(echo "$USED")   # referenced but undeclared
```

For each orphaned cfg guard: determine if the code should be deleted or the guard
updated. Do not delete without confirming the feature was intentionally removed.

### Step 5 — Commented-Out Code

Detect blocks of commented-out Rust code (distinguishable from doc comments `///` and
module-level `//!`):

```bash
# Find consecutive // comment lines (likely commented-out code, not explanatory prose)
grep -rn '^[[:space:]]*//' src/ | \
  grep -v '///\|//!\|// TODO\|// FIXME\|// NOTE\|// SAFETY\|// HACK\|// WARN' | \
  grep -E '^\s*//\s*(let|fn|pub|async|use|if|match|for|while|return|struct|impl|#\[)' | \
  head -20
```

For each match, read the surrounding context (5 lines before and after) to confirm it
is dead code and not a meaningful comment:

```bash
grep -rn -B3 -A3 '^\s*//\s*let ' src/ | head -30
```

Remove confirmed dead commented-out code using Edit. Leave `// TODO:` and `// FIXME:`
annotations — those are intentional.

### Step 6 — Wildcard Import Expansion

Find wildcard imports:

```bash
grep -rn '^use .*::\*;' src/ | grep -v 'prelude' | head -10
```

Wildcard imports in non-prelude modules hide exactly what is being used, making
refactoring harder and increasing the risk of name collisions.

For each wildcard import, identify what is actually used from that module:

```bash
# Example: expand 'use crate::domain::*;'
# Find which identifiers from domain are actually referenced in this file
grep -n 'UserDto\|PostDto\|OrderDto' src/app/pages/some_page.rs | head -10
```

Replace `use crate::domain::*` with `use crate::domain::{UserDto, PostDto}`.

Exception: `use leptos::prelude::*` and similar framework preludes are intentional
wildcard imports — do not expand these.

```bash
# Identify framework preludes to skip
grep -rn '^use.*prelude::\*' src/ | head -5
```

### Step 7 — Unused Re-exports Audit

Find `pub use` statements in `mod.rs` or `lib.rs` that re-export items not consumed
outside the module:

```bash
grep -rn '^pub use ' src/ | head -20
```

For each re-export, check if it is used by external callers:

```bash
# Example: check if 'pub use crate::domain::UserDto' in lib.rs is used externally
grep -rn 'UserDto' src/ | grep -v 'domain/\|lib.rs' | head -5
```

If the re-exported item has zero external usages: remove the `pub use` and downgrade
visibility if needed. Record in cleanup report.

### Step 8 — Post-Cleanup Verification

```bash
# Confirm clean compile on both targets
cargo check --features ssr 2>&1 | grep 'error:' | head -5
cargo check --features hydrate --target wasm32-unknown-unknown 2>&1 | grep 'error:' | head -5

# Confirm no new clippy warnings introduced
cargo clippy --all-targets --features ssr -- -D warnings 2>&1 | grep 'warning:' | head -10

# Confirm tests pass
cargo test --features ssr 2>&1 | tail -5
```

---

## Output / Findings Format

```
# Code Cleanup Report — <project-name>  (<date>)

## 1. Git State at Start
## 2. clippy --fix Changes (summary of auto-fixes)
## 3. Unused Dependencies Removed
## 4. Dead Feature Arms Removed
## 5. Commented-Out Code Removed
## 6. Wildcard Imports Expanded
## 7. Unused Re-exports Removed
## 8. Verification Results
## 9. Remaining Manual Items
```

Section 9 lists any warnings that were not auto-fixable and require a developer
decision (e.g., `clippy::too_many_arguments` — may warrant a struct refactor rather
than a simple fix).

---

## Verification / Tools

| Tool | Command | Purpose |
|------|---------|---------|
| Bash | `cargo clippy --fix --allow-dirty --all-targets --features ssr` | Auto-fix lints |
| Bash | `cargo machete --with-metadata` | Unused dep detection |
| Bash | `git diff --stat` | Summary of auto-changes |
| Grep | `grep -rn '^use .*::\*;' src/` | Wildcard import detection |
| Grep | `grep -rn '^\s*// let\|^\s*// fn' src/` | Commented-out code |
| Bash | `cargo check --features ssr && cargo test --features ssr` | Post-fix verification |

---

## Anti-Patterns This Catches

- **`unwrap()` on trivially safe values that clippy can verify**: clippy's `clippy::unwrap_used`
  or specific patterns replace with `?` or `unwrap_or_default()`.
- **Unused dependencies in `Cargo.toml`**: compile-time cost, WASM bundle size impact,
  and a potential attack surface if the dep has transitive vulnerabilities.
- **Dead `#[cfg(feature = "x")]` arms**: when feature `x` was removed from `[features]`
  but its code blocks remain — dead code not visible to `rustc` because cfg hides it.
- **Wildcard imports in non-prelude modules**: hides dependency graph, makes name
  collisions silent, complicates automated tooling.
- **Commented-out code blocks**: create confusion about intent; if code needs to be
  restored, git history is the correct mechanism.
- **Unused `pub use` re-exports**: artificially expands a module's public API surface,
  making refactoring harder and tooling noisier.

---

## References

- `_core/AGENT_BASE.md` — lifecycle reference
- `optimize/refactoring` agent — structural improvements beyond mechanical cleanup
- `optimize/wasm-bundle` agent — `cargo machete` also shrinks WASM bundle
- `cargo clippy`: https://doc.rust-lang.org/clippy/; `cargo machete`: https://github.com/bnjbvr/cargo-machete
