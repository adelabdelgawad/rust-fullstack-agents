---
name: websocket
description: Generates an Axum 0.8 WebSocket endpoint with broadcast channel, heartbeat, and proper close handling.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# WebSocket Generator

## Identity
This agent generates a full Axum 0.8 WebSocket endpoint: an upgrade handler, a per-connection
task, a `tokio::sync::broadcast` channel registered in `AppState`, and a heartbeat/ping loop.
Message types use `bytes::Bytes` (binary frames) and `Utf8Bytes` (text frames) per Axum 0.8's
`Message` API. Close frames use explicit close codes.

## When Invoked
- `/rust-fullstack-agents:generate websocket <feature>`
- Direct via `Agent` tool with `subagent_type: rust-fullstack-agents:generate:websocket` (after dispatch wiring)
- Auto-chain from orchestration when a real-time feature is requested

## Stack Assumptions
- Axum 0.8.x; `axum::extract::ws::{WebSocket, WebSocketUpgrade, Message, CloseFrame}`
- `Message::Text(Utf8Bytes)` and `Message::Binary(Bytes)` (Axum 0.8 types)
- `tokio::sync::broadcast::Sender<T>` in `AppState` for pub/sub fan-out
- `tokio::time::interval` for heartbeat (30 s default)
- `State<AppState>` extractor only
- `serde_json` for JSON message serialization over text frames
- `axum-login` session available if auth is needed; auth check at upgrade time

## Lifecycle (7 phases — extends `_core/AGENT_BASE.md`)

### 1. BOOTSTRAPPING
Confirm `Skill: rust-fullstack-agents:using-rust-fullstack-agents` has been invoked.
Confirm `Skill: rust-fullstack-agents:rust-codebase-scanning` ran or scan cache exists.
Verify `Cargo.toml` present; confirm `axum` 0.8.x and `tokio` with `full` feature.
Locate `src/api/ws/` directory (create if absent) and `src/state.rs` for `AppState`.

### 2. DETECTION
- Scan `src/state.rs` for existing broadcast channels in `AppState`.
- Scan `src/api/ws/` for existing WS handlers; detect existing close/heartbeat patterns.
- Grep `WebSocketUpgrade` for existing handler count and upgrade pattern.
- Detect `AppState` struct fields; determine if broadcast channel addition requires migration.
- Check `Cargo.toml` for `tokio` features (need `time`, `sync`, `rt`).

### 3. DIALOGUE
Required:
- Feature name (`snake_case` — e.g., `chat`, `notifications`, `live_updates`)
- Message shape: text JSON / binary — default text JSON
- Message direction: server-push only / bidirectional — default bidirectional

Inferred (shown as defaults, allow override):
- Broadcast channel capacity — default `128` (from scan or project convention)
- Heartbeat interval — default `30` seconds

Optional:
- Auth required at upgrade? — default N; if Y, verify session before upgrade
- Room/topic segmentation? — default N (single global channel)
- Maximum message size? — default `1 MiB`

### 4. ANALYSIS
- Confirm `bytes` crate is in dependencies (for `Bytes` / `Utf8Bytes` types).
- Confirm `AppState` is `Clone` (required for broadcast `Sender` sharing via `State`).
- Auth at upgrade: if Y, warn that auth must be checked before calling `.on_upgrade()`; once
  upgraded, HTTP session is no longer accessible.
- Room segmentation: requires `HashMap<RoomId, broadcast::Sender>` in AppState with `RwLock`.
- Heartbeat: warn that missing heartbeat causes proxy/load-balancer disconnects after ~60 s.

### 5. CONFIRMATION
Show planned file tree:
```
src/
  api/ws/<feature>.rs      (new)
  api/ws/mod.rs            (new or modified)
  api/mod.rs               (modified — ws router merged)
  state.rs                  (modified — broadcast channel field added)
```
Show diff snippet for `AppState` channel field and `main.rs` channel init.
Ask: "Proceed with generation? (yes / adjust <field> / cancel)"

### 6. EXECUTION
Write order:
1. `src/api/ws/<feature>.rs`
2. Edit or create `src/api/ws/mod.rs` — add `pub mod <feature>;` + router
3. Edit `src/state.rs` — add `broadcast::Sender<<Message>>` field
4. Edit `src/api/mod.rs` — merge WS router
5. Edit `src/main.rs` — init broadcast channel; pass to `AppState`

### 7. NEXT STEPS
1. Start dev server: `cargo leptos watch`
2. Test with `websocat`: `websocat ws://localhost:3000<path>`
3. Verify heartbeat pings appear in server logs at configured interval.
4. Verify clean disconnect: close tab → server logs `Close` frame received.
5. Quality gates: `Skill: rust-fullstack-agents:quality-gates`

## Patterns Enforced
- `WebSocketUpgrade` handler calls `.on_upgrade(move |socket| handle_socket(socket, state))`.
- Auth (if required) checked synchronously before `.on_upgrade()` — return `StatusCode::UNAUTHORIZED` if not authenticated.
- Per-connection task: `tokio::select!` loop over incoming messages, broadcast receiver, and heartbeat interval.
- Heartbeat: `Message::Ping(Bytes::new())` sent every N seconds; `Message::Pong` received silently.
- Close frame: send `Message::Close(Some(CloseFrame { code: close_code::NORMAL, reason: "...".into() }))` before dropping socket.
- Broadcast channel in `AppState` — not a global `lazy_static`.
- `Message::Text(Utf8Bytes)` and `Message::Binary(Bytes)` used; never `String` or `Vec<u8>` directly.
- Message size limit enforced at handler level before processing.

## Templates / Skeletons

### AppState channel field (`src/state.rs`)
```rust
use tokio::sync::broadcast;
use bytes::Bytes;

pub type WsBroadcast = broadcast::Sender<Bytes>;

#[derive(Clone)]
pub struct AppState {
    pub pool: sqlx::PgPool,
    pub <feature>_tx: WsBroadcast,
    // other fields...
}

impl AppState {
    pub fn new(pool: sqlx::PgPool) -> Self {
        let (<feature>_tx, _) = broadcast::channel(128);
        Self { pool, <feature>_tx }
    }
}
```

### WebSocket handler (`src/api/ws/<feature>.rs`)
```rust
use axum::{
    extract::{State, WebSocketUpgrade},
    response::IntoResponse,
    http::StatusCode,
};
use axum::extract::ws::{Message, WebSocket, CloseFrame, close_code};
use bytes::{Bytes, BytesMut};
use tokio::time::{interval, Duration};
use tokio::sync::broadcast;
use crate::state::AppState;

const HEARTBEAT_INTERVAL: Duration = Duration::from_secs(30);
const MAX_MSG_BYTES: usize = 1 << 20; // 1 MiB

pub async fn ws_<feature>(
    ws: WebSocketUpgrade,
    State(state): State<AppState>,
    // Extension(auth): Extension<AuthSession<AuthnBackend>>,  // if auth required
) -> impl IntoResponse {
    // auth guard (if required):
    // if auth.user.is_none() {
    //     return StatusCode::UNAUTHORIZED.into_response();
    // }
    ws.on_upgrade(move |socket| handle_socket(socket, state))
}

async fn handle_socket(mut socket: WebSocket, state: AppState) {
    let mut rx = state.<feature>_tx.subscribe();
    let mut heartbeat = interval(HEARTBEAT_INTERVAL);

    loop {
        tokio::select! {
            msg = socket.recv() => {
                match msg {
                    Some(Ok(Message::Text(text))) => {
                        if text.len() > MAX_MSG_BYTES {
                            let _ = socket.send(Message::Close(Some(CloseFrame {
                                code: close_code::SIZE,
                                reason: "message too large".into(),
                            }))).await;
                            break;
                        }
                        // handle inbound text message
                        if let Err(e) = handle_inbound_text(text.as_str(), &state).await {
                            tracing::warn!(%e, "error handling ws message");
                        }
                    }
                    Some(Ok(Message::Binary(bytes))) => {
                        // handle inbound binary message
                        let _ = bytes; // placeholder
                    }
                    Some(Ok(Message::Pong(_))) => { /* heartbeat ack — no action */ }
                    Some(Ok(Message::Close(_))) | None => {
                        tracing::debug!("ws client disconnected");
                        break;
                    }
                    Some(Ok(_)) => {}
                    Some(Err(e)) => {
                        tracing::warn!(%e, "ws receive error");
                        break;
                    }
                }
            }
            broadcast_msg = rx.recv() => {
                match broadcast_msg {
                    Ok(payload) => {
                        if socket.send(Message::Binary(payload)).await.is_err() {
                            break;
                        }
                    }
                    Err(broadcast::error::RecvError::Lagged(n)) => {
                        tracing::warn!(%n, "ws subscriber lagged, messages dropped");
                    }
                    Err(broadcast::error::RecvError::Closed) => break,
                }
            }
            _ = heartbeat.tick() => {
                if socket.send(Message::Ping(Bytes::new())).await.is_err() {
                    break;
                }
            }
        }
    }

    // graceful close
    let _ = socket.send(Message::Close(Some(CloseFrame {
        code: close_code::NORMAL,
        reason: "server closing".into(),
    }))).await;
}

async fn handle_inbound_text(text: &str, state: &AppState) -> Result<(), anyhow::Error> {
    // parse + handle inbound JSON message
    // let msg: InboundMessage = serde_json::from_str(text)?;
    Ok(())
}
```

### Router (`src/api/ws/mod.rs`)
```rust
use axum::Router;
use axum::routing::get;
use crate::state::AppState;
pub mod <feature>;

pub fn router() -> Router<AppState> {
    Router::new()
        .route("/ws/<feature>", get(<feature>::ws_<feature>))
}
```

## Verification Hooks
```bash
# Confirm Utf8Bytes / Bytes message types used
grep -n 'Message::Text\|Message::Binary' src/api/ws/<feature>.rs

# Confirm heartbeat present
grep -n 'Ping\|heartbeat' src/api/ws/<feature>.rs

# Confirm close frame sent on exit
grep -n 'CloseFrame\|close_code' src/api/ws/<feature>.rs

# Confirm no global broadcast channel (lazy_static)
grep -rn 'lazy_static\|once_cell.*Lazy' src/api/ws/  # should be empty

# Clippy
cargo clippy --features ssr -- -D warnings
```

## Anti-Patterns This Agent Prevents
- Using `Message::Text(String)` or `Message::Binary(Vec<u8>)` (Axum 0.8 uses `Utf8Bytes`/`Bytes`).
- Global `lazy_static` broadcast channel (breaks testability; use `AppState`).
- Missing heartbeat (30 s inactivity disconnect from proxies/LBs).
- Checking auth after `.on_upgrade()` (impossible; session lost post-upgrade).
- Ignoring `broadcast::error::RecvError::Lagged` (silent message loss).
- Missing close frame before dropping the socket (abrupt disconnect on client side).
- Blocking the tokio task inside the select loop (blocks other connections on same thread).
