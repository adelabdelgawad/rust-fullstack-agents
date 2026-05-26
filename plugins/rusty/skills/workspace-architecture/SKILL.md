---
name: workspace-architecture
description: Structure Cargo workspaces for Leptos+Axum+SQLx projects. Auto-triggers when scaffolding a workspace, adding a new crate member, or centralizing dependency versions.
---

# Workspace Architecture

## When to Use

Invoke before:
- Scaffolding any new Cargo workspace (`Cargo.toml` with `[workspace]`).
- Adding a new member crate to an existing workspace.
- Centralizing or pinning dependency versions in `[workspace.dependencies]`.
- Deciding whether a Leptos project needs a workspace at all.

## Core Patterns

### Pattern 1 — Virtual Workspace Root

Use `resolver = "2"` (resolver 3 requires Rust 1.84+). The root `Cargo.toml` has no `[package]`; it only declares members.

```rust
// Cargo.toml (workspace root)
[workspace]
resolver = "2"
members = [
    "app",        # Leptos crate (ssr + hydrate features)
    "server",     # Axum binary, ssr-only
    "shared",     # domain types shared across members
]

[workspace.package]
version     = "0.1.0"
edition     = "2021"
rust-version = "1.75"
authors     = ["Team <team@example.com>"]

[workspace.dependencies]
leptos        = { version = "0.7", features = [] }
axum          = "0.7"
tokio         = { version = "1", features = ["full"] }
sqlx          = { version = "0.8", features = ["runtime-tokio-rustls", "postgres", "uuid", "chrono"] }
serde         = { version = "1", features = ["derive"] }
thiserror     = "2"
```

Anti-pattern — duplicating version pins per member:
```rust
// BAD: each member pins its own version — drift guaranteed
// app/Cargo.toml
leptos = { version = "0.7.2" }
// server/Cargo.toml
leptos = { version = "0.7.0" }  // ← silent mismatch
```

### Pattern 2 — Member Inherits Workspace Deps

Members reference workspace pins via `.workspace = true`. Members MAY add feature flags that are not in the root pin.

```rust
// app/Cargo.toml
[package]
name    = "app"
version.workspace = true
edition.workspace = true

[dependencies]
leptos  = { workspace = true, features = ["csr"] }         # adds member-specific feature
sqlx    = { workspace = true, features = ["chrono"] }       # extra feature on top of workspace pin
serde   = { workspace = true }                              # no extra features needed
```

Anti-pattern — `optional = true` in workspace dep table:
```rust
// BAD: [workspace.dependencies] cannot use optional = true — Cargo rejects this
[workspace.dependencies]
my-crate = { version = "1", optional = true }  // ← compile error
```
Fix: declare `optional = true` only in the member's `[dependencies]` table.

### Pattern 3 — Feature Additive Rule

Cargo unifies features across the dependency graph. Features are strictly additive. `default-features = false` is NOT guaranteed to suppress transitive defaults.

```rust
// If any member enables a feature, ALL members see it at link time.
// Use dep: prefix to suppress implicit features created by optional deps.

[features]
ssr      = ["dep:axum", "leptos/ssr"]
hydrate  = ["dep:wasm-bindgen", "leptos/hydrate"]
```

Anti-pattern — relying on default-features = false to isolate:
```rust
// BAD: transitive deps can re-enable defaults; do not assume isolation
sqlx = { workspace = true, default-features = false }
// If another crate in the workspace enables sqlx defaults, this member sees them too.
```

### Pattern 4 — Single-Crate vs Workspace Decision

Default to a **single crate** for Leptos projects. Add a workspace only when:
1. You have server-only code that must not compile to WASM.
2. You have multiple distinct binaries (e.g., CLI tool + web server).
3. You need strict layer boundaries enforced by the compiler.

```rust
// Single-crate: simpler, cargo-leptos works out of the box
[package]
name = "my_app"

[features]
ssr     = ["leptos/ssr", "axum", ...]
hydrate = ["leptos/hydrate", "wasm-bindgen", ...]

[dependencies]
leptos       = { version = "0.7", features = [] }
axum         = { version = "0.7", optional = true }
wasm-bindgen = { version = "0.2", optional = true }
```

Anti-pattern — workspace for simple apps:
```rust
// BAD: 3-crate workspace for a CRUD app that could be a single crate.
// Adds ~30% build time overhead with no architectural benefit.
```

## Anti-Patterns to Block

- `resolver` missing or set to `"1"` in workspace root → set `resolver = "2"` always.
- `optional = true` inside `[workspace.dependencies]` → move `optional = true` to the member crate.
- Version duplicated in both `[workspace.dependencies]` and member `[dependencies]` without `.workspace = true` → remove member pin, use `.workspace = true`.
- Workspace created for a simple single-binary Leptos app with no shared crates → use single-crate layout instead.
- `edition` or `rust-version` not centralized under `[workspace.package]` → inherit via `.workspace = true` in every member.
- `default-features = false` relied on for security/feature isolation without auditing transitive graph → document the assumption, run `cargo tree -f "{p} {f}"` to verify.

## Verification Hooks

```bash
# Confirm resolver = "2" is present
grep -n 'resolver' Cargo.toml

# Detect members with version pins that bypass workspace
grep -rn 'version\s*=' */Cargo.toml | grep -v 'workspace\s*=\s*true' | grep -v '^\s*#'

# Detect optional = true in workspace dependencies table
awk '/^\[workspace\.dependencies\]/,/^\[/' Cargo.toml | grep 'optional'

# Show full feature unification tree (audit feature drift)
cargo tree --workspace -e features -f "{p} {f}"
```

## References

- https://doc.rust-lang.org/cargo/reference/workspaces.html
- https://doc.rust-lang.org/cargo/reference/features.html
- https://doc.rust-lang.org/cargo/reference/resolver.html
