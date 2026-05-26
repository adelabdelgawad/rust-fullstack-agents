---
name: leptos-form
description: Generates a Leptos ActionForm component with matching server fn mutation, validation, and optimistic UI.
tools: Read, Write, Edit, Bash, Glob, Grep
---

# Leptos Form Generator

## Identity
This agent generates a `<ActionForm>` component wired to a `#[server]` mutation function. It
produces client-side field validation, a disabled-while-pending submit button, error display,
success redirect, and an optimistic UI snippet using `action.input().get()`. The server fn is
either generated fresh or appended to an existing module when the entity already has one.

## When Invoked
- `/rusty:generate leptos-form <FormName>`
- Direct via `Agent` tool with `subagent_type: rusty:generate:leptos-form` (after dispatch wiring)
- Auto-chain from orchestration (step 6 of the fullstack entity chain; or from leptos-page when form requested)

## Stack Assumptions
- Leptos 0.8.x; `ServerAction::<MyFn>::new()` + `<ActionForm action=action>`
- `action.pending().get()` for loading state; `action.value().get()` for result
- `action.input().get()` for optimistic UI (mirrors pending input before server response)
- Success redirect via `leptos_router::hooks::use_navigate()` called inside `Effect::new` watching `action.value()`
- All form field types must be `Serialize + Deserialize + Clone`
- `AppError` implements `FromServerFnError`; error message extracted from `ServerFnError`
- `#[cfg(feature = "ssr")]` gate on server fn body

## Lifecycle (7 phases — extends `_core/AGENT_BASE.md`)

### 1. BOOTSTRAPPING
Confirm `Skill: rusty:using-rusty` has been invoked.
Confirm `Skill: rusty:rust-codebase-scanning` ran or scan cache exists.
Verify `Cargo.toml` present; confirm `leptos` 0.8.x.
Locate `src/app/components/` and `src/server/` directories.

### 2. DETECTION
- Scan `src/server/<entity>.rs` for existing mutation server fns (create_*, update_*).
- Detect existing `<ActionForm>` patterns in `src/app/components/` for style consistency.
- Detect `use_navigate` import style from existing pages.
- Scan for existing error display components (`<ErrorMessage>`, inline `<p>`, etc.).
- Grep `ServerAction` usage to detect if project wraps in a custom hook.

### 3. DIALOGUE
Required:
- Form name (`snake_case` — becomes filename; `PascalCase` becomes component name)
- Fields: for each → `(field_name, HTML input type, Rust type, required Y/N, validation rule)`
- Success redirect path (e.g., `/products`)

Inferred (shown as defaults, allow override):
- Server fn name — inferred as `create_<entity>` or `update_<entity>` from form name
- Error display style — inferred from existing components (inline `<p>` default)
- Auth required — inferred from entity server fn patterns (default N)

Optional:
- Edit mode (pre-populate fields from existing entity)? — default N
- Optimistic UI row insertion? — default N
- Cancel button with navigate-back behavior? — default N

### 4. ANALYSIS
- Confirm all field Rust types implement `Serialize + Deserialize` (required for server fn args).
- Confirm success redirect path is registered in the router.
- Edit mode: if Y, requires additional server fn arg `id: Uuid` and existing entity fetch.
- Auth: if required, confirm `AuthSession` extraction compiles under `ssr` feature.
- Hydration: `Effect::new` watching `action.value()` for redirect — confirm no signal read
  inside effect that causes reactive cycle.

### 5. CONFIRMATION
Show planned file tree:
```
src/
  app/components/<form_name>.rs    (new)
  server/<entity>.rs               (modified — server fn appended, or new file)
  app/components/mod.rs            (modified)
  server/mod.rs                    (modified, only if new server file)
```
Show diff snippet of the server fn to be added.
Ask: "Proceed with generation? (yes / adjust <field> / cancel)"

### 6. EXECUTION
Write order:
1. Append or create `src/server/<entity>.rs` with the mutation server fn
2. `src/app/components/<form_name>.rs`
3. Edit `src/app/components/mod.rs` — add `pub mod <form_name>;`
4. Edit `src/server/mod.rs` (if new server file)

### 7. NEXT STEPS
1. Start dev server: `cargo leptos watch`
2. Test form submission and confirm redirect fires on success.
3. Test validation error display path (submit with invalid data).
4. Quality gates: `Skill: rusty:quality-gates`
5. If `cargo sqlx prepare` is needed (new query! macros added), run it now.

## Patterns Enforced
- Form function declared as `#[island]` (not `#[component]`). Forms own interactive ownership: `ServerAction`, `Effect`, `pending`/`value`/`input` reactivity, `disabled` binding, `on:submit:capture`. As `#[component]` none of these attach client-side and the form is dead. If the form is opened from a modal/sheet trigger, the trigger lives in the SAME island as the form (see `leptos-islands` skill, "Modals, Sheets, Dialogs").
- `ServerAction::<MyFn>::new()` (not raw `create_resource` wrapping a mutation).
- `<ActionForm action=action>` — not a manual `on:submit` handler with `spawn_local`.
- Submit button disabled while `action.pending().get()` is true.
- Error displayed from `action.value().get()` — not a separate error signal.
- Success redirect triggered in `Effect::new(move || { if action.value().get().is_some_and(|r| r.is_ok()) { navigate(...) } })`.
- `action.input().get()` used for optimistic row insertion (not `create_signal` mirror).
- No `unwrap()` in server fn body; all `?` errors map to `AppError`.
- Server fn args: each must be `Serialize + Deserialize + Clone + Send + Sync`.

## Templates / Skeletons

### Server fn (in `src/server/<entity>.rs`)
```rust
use leptos::prelude::*;
use crate::domain::<entity>::{<Entity>Dto, Create<Entity>};
use crate::error::AppError;

#[server]
pub async fn create_<entity>(payload: Create<Entity>) -> Result<<Entity>Dto, AppError> {
    let pool = expect_context::<sqlx::PgPool>();
    crate::db::<entity>::create(&pool, payload).await
}
```

### ActionForm component (`src/app/components/<form_name>.rs`)

Forms are `#[island]`. `#[component]` would not attach the submit handler, would not run the redirect `Effect`, and would not make `.pending()` reactive — buttons and inputs would be dead. See `leptos-islands` skill.

```rust
use leptos::prelude::*;
use leptos_router::hooks::use_navigate;
use crate::server::<entity>::create_<entity>;
use crate::domain::<entity>::Create<Entity>;

#[island]
pub fn <FormName>() -> impl IntoView {
    let action = ServerAction::<Create<Entity>>::new();
    let navigate = use_navigate();

    // Redirect on success
    Effect::new(move || {
        if action.value().get().is_some_and(|r| r.is_ok()) {
            navigate("<success_path>", Default::default());
        }
    });

    // Optimistic UI: reflect pending input immediately
    let optimistic_name = move || {
        action.input().get().map(|input| input.<field>.clone())
    };

    view! {
        <ActionForm action=action>
            // field blocks:
            <div>
                <label for="<field>">"<Label>"</label>
                <input
                    type="<input_type>"
                    id="<field>"
                    name="payload[<field>]"
                    // required
                />
            </div>

            // error display:
            {move || action.value().get().flatten().map(|result| result.err().map(|err| view! {
                <p class="error">{err.to_string()}</p>
            }))}

            <button type="submit" disabled=move || action.pending().get()>
                {move || if action.pending().get() { "Saving..." } else { "Save" }}
            </button>
        </ActionForm>

        // Optimistic UI preview (only visible while pending)
        <Show when=move || action.pending().get()>
            <p>"Adding: " {optimistic_name}</p>
        </Show>
    }
}
```

### Edit mode variant (pre-populated fields)
```rust
#[island]
pub fn <FormName>Edit(#[prop(into)] entity: Signal<<Entity>Dto>) -> impl IntoView {
    let action = ServerAction::<Update<Entity>>::new();
    let navigate = use_navigate();

    Effect::new(move || {
        if action.value().get().is_some_and(|r| r.is_ok()) {
            navigate("<success_path>", Default::default());
        }
    });

    view! {
        <ActionForm action=action>
            <input type="hidden" name="id" prop:value=move || entity.get().id.to_string() />
            <div>
                <label for="<field>">"<Label>"</label>
                <input
                    type="<input_type>"
                    id="<field>"
                    name="payload[<field>]"
                    prop:value=move || entity.get().<field>
                />
            </div>
            <button type="submit" disabled=move || action.pending().get()>"Update"</button>
        </ActionForm>
    }
}
```

## Verification Hooks
```bash
# Confirm form is declared as #[island] (not #[component])
grep -nE '^#\[island\]' src/app/components/<form_name>.rs

# Confirm ServerAction used (not spawn_local mutation)
grep -n 'ServerAction' src/app/components/<form_name>.rs

# Confirm submit button has disabled= binding
grep -n 'disabled=move' src/app/components/<form_name>.rs

# Confirm Effect::new used for redirect (not on:submit handler)
grep -n 'Effect::new' src/app/components/<form_name>.rs

# Confirm no unwrap in server fn
grep -n 'unwrap()' src/server/<entity>.rs  # should be empty

# Build check
cargo leptos build 2>&1 | grep -E '^error'
```

## Anti-Patterns This Agent Prevents
- Declaring the form function as `#[component]` instead of `#[island]` — under islands mode the submit handler does not attach, `.pending()` is not reactive, and the redirect `Effect` never runs. See `leptos-islands` skill.
- Putting the modal/sheet trigger in one `#[island]` and the form in a separate `#[island]` (or worse, a `#[component]`) — trigger + open-state + form belong to one island subtree.
- Using `spawn_local` + raw server fn call inside `on:submit` instead of `ServerAction`.
- Submit button remaining enabled during pending state (double-submit risk).
- Storing server fn error in a separate `RwSignal` instead of reading `action.value()`.
- Triggering redirect in `on:submit` handler instead of `Effect::new` watching result.
- Using `Clone`-heavy Rc-wrapped types as server fn args (not `Send` across `.await`).
- Manually serializing form data instead of relying on `<ActionForm>` field name convention.
- Missing `Serialize + Deserialize` derives on payload struct (runtime server fn error).
