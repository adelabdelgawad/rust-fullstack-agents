---
name: optimize-wasm-bundle
description: Reduce Leptos 0.8 WASM bundle size via wasm-release profile tuning, wasm-opt configuration, islands adoption, unused-dependency pruning, and default-features auditing, with before/after size reporting.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Optimize / WASM Bundle

## Identity

Specifically targets the size of the WASM binary delivered to the browser. Large WASM
bundles increase Time-to-Interactive on slow connections and degrade Lighthouse scores.
Works by tuning compile-time options, pruning dead code, and ensuring cargo-leptos 0.3+
tooling is correctly configured. Reports bundle size before and after each change.

Precondition: `rust-codebase-scanning` cache is present. `cargo-leptos` must be installed.
The project must have `[package.metadata.leptos]` in `Cargo.toml`.

---

## When Invoked

- Bundle size measurement before a production release.
- Bundle exceeds size budget (> 1 MB compressed) or Lighthouse flags large WASM.
- A new dependency was added and bundle size increased unexpectedly.
- `optimize/performance` agent recommends WASM profile tuning.

---

## Process / Lifecycle

### Step 1 — Baseline Measurement

Build the WASM bundle in release mode and measure:

```bash
# Release build
cargo leptos build --release 2>&1 | tail -10

# Find the WASM output file
find target/site -name '*.wasm' -o -name '*.wasm.gz' 2>/dev/null | sort

# Raw sizes
find target/site -name '*.wasm' | xargs wc -c

# Gzipped sizes (what the browser actually downloads)
find target/site -name '*.wasm' | xargs gzip -c | wc -c
```

Record the baseline:

| Metric | Value |
|--------|-------|
| Raw WASM size | X MB |
| Gzip WASM size | X KB |
| Build profile used | ? |

### Step 2 — wasm-release Profile Audit

Check if `[profile.wasm-release]` exists and is linked from `[package.metadata.leptos]`:

```bash
grep -A12 '\[profile\.wasm-release\]' Cargo.toml
grep 'lib-profile-release' Cargo.toml
```

Expected configuration:

```toml
[package.metadata.leptos]
lib-profile-release = "wasm-release"

[profile.wasm-release]
inherits = "release"
opt-level = "z"     # size-optimised (vs "s" or "3")
lto = true
codegen-units = 1
panic = "abort"
strip = true        # strips debug symbols from WASM output
```

Apply any missing knobs via Edit tool. Key differences from the server release profile:
- `opt-level = "z"`: minimise size over speed (opposite of server where "3" is better)
- `strip = true`: removes symbol names from the WASM binary; safe for production WASM
- `panic = "abort"`: removes unwind tables (significant size saving)

Effect of each setting on bundle size (approximate):
- `opt-level = "z"` vs `"3"`: 5-15% reduction
- `lto = true`: 10-20% reduction (whole-program dead code elimination)
- `codegen-units = 1`: enables LTO; required for LTO to work
- `panic = "abort"`: 5-10% reduction (no unwind tables)
- `strip = true`: 2-5% reduction

### Step 3 — wasm-opt Configuration

`wasm-opt` (Binaryen) runs after the Rust compiler. cargo-leptos 0.3+ includes it by
default. Confirm it is wired and tune features:

```toml
[package.metadata.leptos]
wasm-opt-features = ["-O2", "--strip-debug"]
```

If `wasm-opt` is missing, install from https://github.com/WebAssembly/binaryen/releases
or via `cargo install wasm-opt`. Verify by running manually:

```bash
wasm-opt -Oz --strip-debug -o /tmp/app_opt.wasm target/site/pkg/app_bg.wasm
wc -c target/site/pkg/app_bg.wasm /tmp/app_opt.wasm
```

### Step 4 — Islands Boundary Audit (Correctness AND Size)

Under `leptos/islands` the attributes mean the opposite of intuition from React/full-hydration:

- `#[component]` is **server-only**, ships **zero WASM**, runs no client code. Correct for layouts, page shells, headers/footers, sidebars, navbars, cards, static tables, read-only detail panes, typography.
- `#[island]` **server-renders AND hydrates**. Ships WASM for this subtree. Correct for forms, modals, sheets, dropdowns, filters, toggles, accordions, pagination, row actions, search inputs, anything with `on:` handlers or signals.

Two failure modes that this audit catches:

1. **Interactive code declared as `#[component]`** (correctness bug — produces dead UI). The page may also "feel" smaller because the WASM-bound code path is gone, but only because the interactivity is broken.
2. **Static-only code declared as `#[island]`** (size bug — wastes WASM bytes on something that never needs reactivity).

Check current component vs island ratio (sanity, not a hard target):

```bash
COMP=$(grep -rn '#\[component\]' src/ | wc -l)
ISLE=$(grep -rn '#\[island\]' src/ | wc -l)
echo "components: $COMP / islands: $ISLE"
```

#### 4a. Interactive components misdeclared as `#[component]` (correctness)

`#[component]` files that contain `on:`/signal/Effect/ServerAction are dead UI under islands mode and MUST be promoted to `#[island]`. This is also a size issue indirectly — the only way to fix it is to ship the WASM for that island.

```bash
# Find #[component] files with interactive primitives — must become #[island]
for f in $(grep -rln '#\[component\]' src/); do
  if grep -qE 'on:(click|input|change|submit)|RwSignal::new|Memo::new|Effect::new|ServerAction::<' "$f"; then
    echo "PROMOTE TO ISLAND (correctness, not size): $f"
  fi
done
```

Defer this finding to `agents/review/hydration` for fix guidance.

#### 4b. Static `#[island]`s — bytes wasted on non-interactive code (size)

An `#[island]` that contains no `on:`/signal/Effect/ServerAction ships WASM for code that has no client reactivity. Demote to `#[component]`.

```bash
# Find #[island] files with NO interactive primitives — demote to #[component]
for f in $(grep -rln '#\[island\]' src/); do
  if ! grep -qE 'on:(click|input|change|submit)|RwSignal::new|Memo::new|Effect::new|ServerAction::<' "$f"; then
    echo "DEMOTE TO COMPONENT (size win): $f"
  fi
done
```

Layouts, navbars, footers, breadcrumbs, page chrome, static cards, server-rendered detail panes, read-only badges — all `#[component]`. They are excluded from WASM entirely.

#### 4c. Island granularity

Pages declared as one giant `#[island]` (covering filter + table + sheet + actions) recreate the React full-hydration model and inflate WASM. Split into per-feature islands: `FilterBarIsland`, `BulkActionBarIsland`, `<Entity>SheetIsland`, `RowActionsIsland`. See `leptos-islands` Anti-pattern 1.

```bash
# Heuristic: an island file > 300 lines almost certainly bundles multiple ownership trees
for f in $(grep -rln '#\[island\]' src/); do
  lines=$(wc -l < "$f")
  if [ "$lines" -gt 300 ]; then
    echo "SPLIT CANDIDATE: $f ($lines lines)"
  fi
done
```

Island props must be `Serialize + Deserialize`. Children passed into an island are server-rendered as static HTML (they do not hydrate); use this deliberately to keep islands small (see `leptos-islands` "Children passed into islands").

### Step 5 — Unused Dependency Pruning

Unused dependencies that are compiled into the WASM bundle inflate its size even if
their code is never called:

```bash
cargo machete --with-metadata 2>&1 | grep 'unused'
```

For WASM-specific impact, focus on deps in the `hydrate` feature or default deps:

```bash
grep -A20 '\[features\]' Cargo.toml | grep 'hydrate\s*='
```

Any dep listed under `hydrate = [...]` that `cargo machete` flags as unused is
directly inflating the WASM bundle.

Additionally audit `default-features = false` discipline for heavy deps:

```bash
grep -rn 'default-features' Cargo.toml */Cargo.toml 2>/dev/null | grep -v 'false'
```

Deps that should have `default-features = false` with explicit feature selection:
- `serde` (only need `derive` feature for WASM consumers)
- `tokio` (WASM doesn't need `rt-multi-thread`)
- `reqwest` or HTTP client used in WASM (avoid TLS features not available in WASM)

For each candidate:

```bash
# Check which features are enabled for a dep
cargo tree -e features -p <dep-name> 2>/dev/null | head -20
```

### Step 6 — Measure After Each Change

After each profile or dependency change, rebuild and measure:

```bash
cargo leptos build --release 2>&1 | tail -5
find target/site -name '*.wasm' | xargs wc -c
find target/site -name '*.wasm' | xargs gzip -c | wc -c
```

Track changes in a running table (columns: Change Applied / Raw MB / Gzip KB / Delta %).

---

## Output / Findings Format

```
# WASM Bundle Optimisation Report — <project-name>  (<date>)

## 1. Baseline Bundle Size
## 2. Profile Configuration (before / after)
## 3. wasm-opt Status
## 4. Island Conversion Candidates
## 5. Unused Deps (WASM impact)
## 6. default-features Audit
## 7. Size After Each Change (table)
## 8. Recommendations Ranked by KB Saved
```

Section 8 ranks by estimated bytes saved: `lto + codegen-units=1` (largest),
`opt-level="z"`, unused dep removal, island conversion, `strip=true` (smallest).

---

## Verification / Tools

| Tool | Command | Purpose |
|------|---------|---------|
| Bash | `cargo leptos build --release` | Release bundle build |
| Bash | `find target/site -name '*.wasm' \| xargs wc -c` | Raw WASM size |
| Bash | `wasm-opt -Oz --strip-debug -o out.wasm in.wasm` | Manual wasm-opt run |
| Bash | `cargo machete --with-metadata` | Unused dep detection |
| Grep | `grep -A12 '\[profile\.wasm-release\]' Cargo.toml` | Profile check |
| Grep | `grep 'lib-profile-release' Cargo.toml` | Profile link check |
| Bash | `cargo tree -e features -p <dep>` | Feature tree for dep |

---

## Anti-Patterns This Catches

- **Missing `[profile.wasm-release]`**: bundle compiled with debug-level optimisations;
  production WASM can be 3-5x larger than necessary.
- **`lib-profile-release` not set in `[package.metadata.leptos]`**: cargo-leptos uses
  the default `release` profile (server profile) for the WASM build, which uses
  `opt-level = "3"` (speed) not `"z"` (size).
- **`default-features = true` on tokio**: pulls in `rt-multi-thread` and `io-util` into
  WASM where they are unavailable; increases bundle size and may fail to compile.
- **Heavy deps without WASM guards**: a crate like `openssl-sys` compiled for WASM
  fails to build; ensure `#[cfg(not(target_arch="wasm32"))]` gates these.
- **Interactive code declared as `#[component]`** (islands mode): produces dead UI. Promote to `#[island]` — see `leptos-islands` skill.
- **Static-only `#[island]`s**: WASM bytes wasted on code with no reactivity. Demote to `#[component]` (zero WASM, server-only).
- **Entire page declared as one mega-`#[island]`**: recreates React full-hydration model and inflates WASM. Split into per-feature islands (FilterBar / BulkActionBar / Sheet / RowActions). See `leptos-islands` Anti-pattern 1.
- **wasm-opt disabled**: skipping Binaryen optimisation leaves 10-20% size reduction
  on the table with no code changes required.

---

## References

- `_core/AGENT_BASE.md` — lifecycle reference
- `optimize/performance` agent — server-side profile tuning (overlaps here)
- `optimize/code-cleanup` agent — `cargo machete` reduces bundle via dep removal
- `debug/hydration-mismatch` agent — islands conversion may expose hydration issues
- Binaryen / wasm-opt: https://github.com/WebAssembly/binaryen
- Rust WASM size guide: https://rustwasm.github.io/docs/book/reference/code-size.html
