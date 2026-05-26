---
name: axum-websocket
description: Implement WebSocket handlers in Axum 0.8 with correct Message types, broadcast rooms via tokio broadcast channels, heartbeat pings, and proper close-code handling. Auto-triggers when adding WebSocket routes or real-time messaging to an Axum project.
---

# Axum WebSocket

## When to Use

Invoke before:
- Adding a `WebSocketUpgrade` route to an Axum router.
- Implementing a chat room, live feed, or pubsub broadcast over WebSocket.
- Writing heartbeat / ping-pong keepalive logic.
- Choosing between plain Axum WebSocket and Leptos WebSocket-over-server-fn.
- Handling WebSocket close codes or error cleanup.

## Core Patterns

### Pattern 1 — Basic Upgrade Handler (0.8)

In Axum 0.8, `Message` variants use `bytes::Bytes` / `bytes::Bytes` (Utf8Bytes), NOT `Vec<u8>` / `String`.

```rust
use axum::{
    extract::WebSocketUpgrade,
    response::Response,
    routing::get,
    Router,
};
use axum::extract::ws::{Message, WebSocket};

pub fn ws_routes() -> Router<AppState> {
    Router::new().route("/ws", get(ws_upgrade_handler))
}

async fn ws_upgrade_handler(ws: WebSocketUpgrade) -> Response {
    ws.on_upgrade(handle_socket)
}

async fn handle_socket(mut socket: WebSocket) {
    while let Some(Ok(msg)) = socket.recv().await {
        match msg {
            Message::Text(text) => {
                // text is Utf8Bytes in 0.8, not String
                if socket.send(Message::Text(text)).await.is_err() {
                    return; // client disconnected
                }
            }
            Message::Binary(data) => {
                // data is bytes::Bytes in 0.8, not Vec<u8>
                if socket.send(Message::Binary(data)).await.is_err() {
                    return;
                }
            }
            Message::Ping(payload) => {
                // axum auto-responds with Pong, but you can handle manually
                let _ = socket.send(Message::Pong(payload)).await;
            }
            Message::Close(_) => return,
            Message::Pong(_) => {}
        }
    }
}
```

### Pattern 2 — Stateful Upgrade with AppState

Pass state into the socket handler via `on_upgrade` closure:

```rust
use axum::extract::{State, WebSocketUpgrade};

async fn ws_upgrade_handler(
    ws: WebSocketUpgrade,
    State(state): State<AppState>,
) -> Response {
    ws.on_upgrade(move |socket| handle_socket(socket, state))
}

async fn handle_socket(mut socket: WebSocket, state: AppState) {
    // state is available throughout the socket lifecycle
}
```

### Pattern 3 — Broadcast Rooms (tokio broadcast)

Shared `broadcast::Sender` in `AppState`. Each connection subscribes with `sender.subscribe()`.

```rust
use tokio::sync::broadcast;

#[derive(Clone)]
pub struct AppState {
    pub pool: PgPool,
    pub chat_tx: broadcast::Sender<ChatMessage>,
}

impl AppState {
    pub fn new(pool: PgPool) -> Self {
        let (chat_tx, _) = broadcast::channel(256);
        Self { pool, chat_tx }
    }
}

#[derive(Clone, serde::Serialize, serde::Deserialize)]
pub struct ChatMessage {
    pub user: String,
    pub body: String,
}

async fn handle_socket(mut socket: WebSocket, state: AppState) {
    let mut rx = state.chat_tx.subscribe();
    let tx = state.chat_tx.clone();

    loop {
        tokio::select! {
            // Inbound: client → broadcast to all
            msg = socket.recv() => {
                match msg {
                    Some(Ok(Message::Text(text))) => {
                        if let Ok(chat_msg) = serde_json::from_str::<ChatMessage>(&text) {
                            let _ = tx.send(chat_msg); // ignore lagged receivers
                        }
                    }
                    Some(Ok(Message::Close(_))) | None => return,
                    _ => {}
                }
            }
            // Outbound: broadcast → this client
            Ok(msg) = rx.recv() => {
                let json = serde_json::to_string(&msg).unwrap_or_default();
                if socket.send(Message::Text(json.into())).await.is_err() {
                    return;
                }
            }
        }
    }
}
```

### Pattern 4 — Heartbeat (Ping/Pong)

Send periodic pings to detect stale connections (RFC 6455):

```rust
use std::time::Duration;
use tokio::time::{interval, Interval};

async fn handle_socket_with_heartbeat(mut socket: WebSocket, state: AppState) {
    let mut heartbeat = interval(Duration::from_secs(30));
    let mut rx = state.chat_tx.subscribe();

    loop {
        tokio::select! {
            _ = heartbeat.tick() => {
                if socket.send(Message::Ping(bytes::Bytes::new())).await.is_err() {
                    return; // connection dead
                }
            }
            msg = socket.recv() => {
                match msg {
                    Some(Ok(Message::Pong(_))) => {
                        // client is alive — heartbeat acknowledged
                    }
                    Some(Ok(Message::Text(text))) => {
                        // handle message
                        let _ = socket.send(Message::Text(text)).await;
                    }
                    Some(Ok(Message::Close(frame))) => {
                        tracing::debug!("WS close: {:?}", frame);
                        return;
                    }
                    None | Some(Err(_)) => return,
                    _ => {}
                }
            }
            Ok(msg) = rx.recv() => {
                let json = serde_json::to_string(&msg).unwrap_or_default();
                if socket.send(Message::Text(json.into())).await.is_err() {
                    return;
                }
            }
        }
    }
}
```

### Pattern 5 — Close Codes (RFC 6455)

```rust
use axum::extract::ws::CloseFrame;

// Normal closure
let _ = socket.send(Message::Close(Some(CloseFrame {
    code: axum::extract::ws::close_code::NORMAL,
    reason: "goodbye".into(),
}))).await;

// Policy violation
let _ = socket.send(Message::Close(Some(CloseFrame {
    code: axum::extract::ws::close_code::POLICY,
    reason: "rate limit exceeded".into(),
}))).await;
```

### Pattern 6 — When to Use Axum WS vs Leptos WebSocket-over-server-fn

| Scenario | Use |
|---|---|
| Non-Leptos client (mobile, JS, other backend) | Plain Axum WebSocket |
| Raw protocol / custom binary framing | Plain Axum WebSocket |
| Custom auth or per-connection state machine | Plain Axum WebSocket |
| Leptos UI real-time updates (reactive signals) | Leptos WS-server-fn (0.8 feature) |
| Leptos SSR + WASM with shared types | Leptos WS-server-fn |

## Anti-Patterns to Block

- Treating `Message::Text` as `String` in 0.8 → it is `Utf8Bytes`; use `.as_str()` or
  `.to_string()` to get a `&str` / `String`.
- Treating `Message::Binary` as `Vec<u8>` in 0.8 → it is `bytes::Bytes`; clone with
  `.to_vec()` only if mutation is needed.
- Not handling `Message::Close` or `None` from `socket.recv()` → leaks socket tasks on disconnect.
- Calling `socket.recv()` without a `select!` when also reading from a channel → one arm blocks
  the other; always use `tokio::select!` for concurrent reads.
- Holding `broadcast::Receiver` lag silently (calling `rx.recv()` after large lag panics) →
  handle `Err(broadcast::error::RecvError::Lagged(n))` explicitly; log and continue or close.
- No heartbeat on long-lived connections → idle connections dropped by proxies/load balancers
  after 60–90 seconds.
- `broadcast::channel` capacity set to 1 or very small → fast senders lag slow receivers;
  set to at least 64–256 for chat/feed scenarios.
- Using plain Axum WebSocket for Leptos UI reactivity → use Leptos WS-server-fn instead;
  plain WS in Leptos requires manual serialization and signal wiring.

## Verification Hooks

```bash
# Detect old Message::Text(String) pattern (0.8 breaking change)
grep -rn 'Message::Text(String\|Message::Text(s) if s ==' src/

# Detect missing close/None handling in WebSocket loops
grep -rn -A20 'while let Some.*socket.recv' src/ | grep -v 'Close\|None\|Err'

# Detect broadcast::channel with tiny capacity
grep -rn 'broadcast::channel(' src/ | grep -v '//' | awk -F'(' '{print $2}' | awk -F')' '{if ($1+0 < 16) print NR": capacity "$1" is very small"}'

# Detect WebSocket handlers missing tokio::select! (single recv without select)
grep -rn -B2 'socket.recv()' src/ | grep -v 'select!\|tokio::select'

# Detect lagged broadcast error not handled
grep -rn 'rx.recv()' src/ | grep -v 'Lagged\|match\|unwrap_or\|ok()'
```

## References

- https://docs.rs/axum/latest/axum/extract/ws/index.html
- https://docs.rs/axum/latest/axum/extract/ws/struct.WebSocket.html
- https://docs.rs/tokio/latest/tokio/sync/broadcast/index.html
- https://github.com/tokio-rs/axum/blob/main/CHANGELOG.md (0.8 — Message type changes)
- https://www.rfc-editor.org/rfc/rfc6455 (WebSocket close codes)
