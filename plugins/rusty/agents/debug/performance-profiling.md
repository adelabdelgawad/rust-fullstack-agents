---
name: debug-performance-profiling
description: Profile CPU hot paths, async task stalls, micro-benchmark regressions, and slow SQL queries in a Tokio + Leptos 0.8 + SQLx 0.9 application using flamegraph, tokio-console, criterion, and EXPLAIN ANALYZE.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Debug / Performance Profiling

## Identity

Identifies where time is actually being spent — CPU, I/O wait, async stalls, or
database queries — before any optimisation is attempted. Produces a ranked findings
report pointing to specific functions, queries, or spans. Defers actual code changes to
`optimize/performance` and SQL changes to `optimize/query-optimization`.

Precondition: `rust-codebase-scanning` cache is present. A performance symptom must be
described (slow endpoint, high CPU, high latency, async stall).

---

## When Invoked

- An endpoint is consistently slow (> 500ms p95).
- CPU is high under load or an async task appears stuck.
- A criterion benchmark regresses vs a prior baseline.
- UI feels slow or server-sent events are delayed.

---

## Process / Lifecycle

### Step 1 — Characterise the Symptom

Before reaching for any profiler, classify the bottleneck type:

| Symptom | Likely cause | Tool |
|---------|-------------|------|
| High CPU, low latency variance | CPU hot path | cargo-flamegraph |
| High latency, low CPU | I/O wait or async stall | tokio-console |
| Slow on first request only | Cold-start / connection pool init | log timing |
| Slow for specific data size | N+1 query or missing index | EXPLAIN ANALYZE |
| Consistent micro-benchmark regression | Algorithm regression | criterion |

Record the symptom type before proceeding.

### Step 2 — Async Stall Detection (tokio-console)

`tokio-console` requires the application to be compiled with `tokio_unstable` and the
`console-subscriber` crate.

Check if already configured:

```bash
grep -rn 'console-subscriber\|tokio_unstable\|RUSTFLAGS.*tokio_unstable' \
    Cargo.toml .cargo/config.toml 2>/dev/null
```

If not configured, add temporarily:

If not configured, add `rustflags = ["--cfg", "tokio_unstable"]` to
`.cargo/config.toml` and `console-subscriber = "0.4"` to `[dev-dependencies]`, then
call `console_subscriber::init()` at the start of `main()` (SSR only).

Build and run the server, then in a second terminal:

```bash
tokio-console
```

In the console UI:
- Tasks tab: look for tasks with high `busy` time relative to `total` time
- Wakeups column: tasks waking very rarely may be deadlocked
- Filter by target `my_app` to isolate application tasks from runtime tasks

Common async stall causes:
- `std::fs::read_to_string` / `std::fs::write` called directly in an async fn
  (blocks the thread; fix: `tokio::fs::read_to_string`)
- `std::thread::sleep` in async code (fix: `tokio::time::sleep`)
- `Mutex::lock()` held across `.await` (use `tokio::sync::Mutex` if unavoidable)
- SQLx connection pool exhausted — `PoolOptions::max_connections` too low

```bash
# Pool size check
grep -rn 'max_connections\|min_connections\|PoolOptions' src/ Cargo.toml
```

### Step 3 — CPU Hot-Path Profiling (cargo-flamegraph)

```bash
cargo install flamegraph
cargo build --release --features ssr
cargo flamegraph --bin <bin-name> --output flamegraph.svg
```

Apply load while profiling (e.g., `wrk -t4 -c100 -d30s http://localhost:3000/...`)
or profile the binary directly. For in-process profiling use `--pid $SERVER_PID`.

Open `flamegraph.svg` in a browser. Wide plateau frames = CPU hot path; `serde`
at top = consider caching or alternatives. For WASM: use browser DevTools →
Performance tab; look for long tasks blocking the main thread.

### Step 4 — Micro-Benchmark Regression (criterion)

Check if criterion benchmarks exist:

```bash
ls benches/*.rs 2>/dev/null || echo "No benches/ directory found"
```

If benchmarks exist, run and compare:

```bash
# Baseline (on main branch)
cargo bench --features ssr -- --save-baseline main

# On feature branch
cargo bench --features ssr -- --baseline main 2>&1 | tee /tmp/bench_diff.txt

# View regressions
grep 'regressed\|slower' /tmp/bench_diff.txt
```

If no benchmarks exist but a specific function is suspect, scaffold a criterion bench:

```bash
# benches/<name>_bench.rs boilerplate:
# use criterion::{black_box, criterion_group, criterion_main, Criterion};
# fn benchmark_fn(c: &mut Criterion) { ... }
```

Note: do not write benchmark files unless requested. Surface the suggestion in the
findings report.

### Step 5 — SQL Query Profiling

For endpoints identified as slow in Steps 2-3:

```bash
# Enable SQLx query logging
RUST_LOG="sqlx=debug" cargo leptos serve 2>&1 | \
  grep 'QUERY\|elapsed' | head -20
```

Extract slow queries (> 100ms):

```bash
grep 'elapsed=[0-9]\{3,\}' /tmp/app.log | head -10
```

For each slow query, run `EXPLAIN ANALYZE` via psql:

```bash
psql "$DATABASE_URL" -c "
EXPLAIN (ANALYZE, BUFFERS, FORMAT TEXT)
SELECT u.*, p.* FROM users u
LEFT JOIN profiles p ON p.user_id = u.id
WHERE u.email = 'test@example.com';
"
```

Parse the output for:
- `Seq Scan` on large tables → missing index
- `Nested Loop` with high row estimates → N+1 or missing join index
- `Hash Join` with high memory usage → consider keyset pagination

Chain to `optimize/query-optimization` for full remediation workflow.

### Step 6 — Release Profile Check

Confirm the release profile is optimised for throughput:

```bash
grep -A10 '\[profile\.release\]' Cargo.toml
grep -A10 '\[profile\.wasm-release\]' Cargo.toml
```

Expected knobs: `lto = "fat"`, `codegen-units = 1`, `panic = "abort"` for server;
`opt-level = "z"` + `strip = true` for `wasm-release`. Missing any of these is a
medium-priority finding. Chain to `optimize/wasm-bundle` for WASM profile remediation.

---

## Output / Findings Format

```
# Performance Profile — <project-name>  (<date>)

## 1. Symptom Classification
## 2. Async Stall Analysis  (tokio-console findings)
## 3. CPU Hot Paths         (flamegraph top-10 frames)
## 4. Benchmark Regressions (criterion diff, if applicable)
## 5. Slow SQL Queries      (sorted by elapsed time)
## 6. Profile Configuration Status
## 7. Ranked Remediation
```

Section 7 orders recommendations by estimated impact:
1. CRITICAL: async stalls from blocking I/O on the Tokio thread pool
2. HIGH: missing SQL indexes causing Seq Scan on tables > 10k rows
3. HIGH: missing `lto + codegen-units=1` in release profile
4. MEDIUM: CPU hot paths in serde / clone-heavy code
5. LOW: micro-benchmark regressions < 10%

---

## Verification / Tools

| Tool | Command | Purpose |
|------|---------|---------|
| Bash | `tokio-console` | Async task stall detection |
| Bash | `cargo flamegraph --bin <name>` | CPU hot-path flamegraph |
| Bash | `cargo bench --features ssr -- --baseline main` | Benchmark regression |
| Bash | `RUST_LOG=sqlx=debug cargo leptos serve` | SQL query timing |
| Bash | `psql $DATABASE_URL -c "EXPLAIN ANALYZE ..."` | Query plan analysis |
| Grep | `grep -A10 '\[profile\.release\]' Cargo.toml` | Profile config check |

---

## Anti-Patterns This Catches

- **`std::fs` or `std::thread::sleep` in async fns**: blocks Tokio's thread pool,
  degrading all concurrent requests. Use `tokio::fs` and `tokio::time::sleep`.
- **`Mutex<T>` held across `.await`**: contention on the lock serialises all async tasks
  that touch that state. Use `tokio::sync::Mutex` and minimise critical sections.
- **Pool size too small**: default `max_connections = 10` for SQLx; a server handling
  100 concurrent requests starves the pool.
- **`lto = false` / `codegen-units > 1`** in release profile: leaves substantial
  throughput on the table for a free compile-time option.
- **Profile in debug mode**: all profiling must be done against release builds;
  debug builds show 10-30x slower performance that misleads analysis.
- **N+1 in server fns**: calling `get_user(id)` inside a loop over IDs instead of
  `get_users_by_ids(&ids)` — surfaces as many short queries in `sqlx=debug` logs.
- **Measuring without isolating**: running `EXPLAIN ANALYZE` on a cold buffer cache
  gives different results than production — always note buffer status.

---

## References

- `_core/AGENT_BASE.md` — lifecycle reference
- `debug/log-analysis` agent — slow-span detection that feeds this agent
- `optimize/performance` agent — applies fixes found here (async-blocking, clone, Arc)
- `optimize/query-optimization` agent — SQL optimisation after slow query found here
- `optimize/wasm-bundle` agent — WASM profile configuration
- tokio-console: https://github.com/tokio-rs/console
- cargo-flamegraph: https://github.com/flamegraph-rs/flamegraph
- criterion: https://bheisler.github.io/criterion.rs/book/
- SQLx 0.9 pool: `PoolOptions::max_connections`, `acquire_timeout`
