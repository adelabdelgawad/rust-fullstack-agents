---
name: leptos-action-form
description: Build progressive-enhancement forms with ActionForm, ServerAction, and optimistic UI. Auto-triggers when adding any form that calls a #[server] fn, implementing mutation UI, or wiring pending/value/input signals to feedback elements.
---

# Leptos Action Form

> **Islands rule (see [[leptos-islands]]):** every form is an `#[island]`. A form has interactive ownership — submit handlers, pending state, field signals, optimistic UI, error display. Declaring a form as `#[component]` produces dead buttons, dead inputs, no `.pending()` reactivity, and no client-side validation. **All examples in this skill are `#[island]` for that reason.** The trigger that opens a modal-hosted form belongs to the same island as the form (see leptos-islands "Modals, Sheets, Dialogs").

## When to Use

Invoke before:
- Adding any `<ActionForm>` or `<MultiActionForm>` component.
- Wiring a `ServerAction` to a mutation `#[server]` fn.
- Implementing loading states, error feedback, or optimistic UI for forms.
- Implementing client-side validation before submission.
- Adding server-side redirect on successful form submission.

## Core Patterns

### Pattern 1 — Basic ActionForm

`ServerAction::<MyServerFn>::new()` creates a typed dispatcher. `<ActionForm action=action>` submits as a plain POST without JS; with JS, upgrades to AJAX with reactive signals.

```rust
use leptos::prelude::*;
use crate::fns::create_comment;

#[island]
pub fn CommentForm(post_id: i64) -> impl IntoView {
    let create = ServerAction::<create_comment>::new();

    view! {
        <ActionForm action=create>
            <input type="hidden" name="post_id" value=post_id />
            <textarea name="body" required></textarea>
            <button type="submit"
                disabled=create.pending()>
                {move || if create.pending().get() { "Posting..." } else { "Post Comment" }}
            </button>
            {move || create.value().get().map(|res| match res {
                Ok(_) => view! { <p class="success">"Comment posted!"</p> }.into_any(),
                Err(e) => view! { <p class="error">{e.to_string()}</p> }.into_any(),
            })}
        </ActionForm>
    }
}
```

Anti-pattern — using a plain `<form>` with `on:submit` for server fn calls:
```rust
// BAD: manual fetch bypasses progressive enhancement; no .pending()/.value() signals;
//      breaks without JS; no automatic CSRF integration
view! {
    <form on:submit=move |ev| {
        ev.prevent_default();
        spawn_local(async move { create_comment(input).await.ok(); });
    }>
```
Fix: use `<ActionForm action=action>` — handles both JS and no-JS modes.

### Pattern 2 — Action Signals for Feedback

`ServerAction` exposes four signals. Use all four correctly:

```rust
#[island]
pub fn EditUserForm(user: User) -> impl IntoView {
    let update = ServerAction::<update_user>::new();

    // .pending() → RwSignal<bool>: true while request in flight
    let is_pending = update.pending();

    // .value() → RwSignal<Option<Result<T,E>>>: last response
    let last_result = update.value();

    // .input() → RwSignal<Option<Input>>: last submitted input
    let last_input = update.input();

    // .version() → Signal<usize>: increments on each dispatch
    // Use to refetch a Resource after mutation completes
    let version = update.version();

    // Refetch the user list whenever this action completes
    let users_resource = Resource::new(
        move || version.get(),    // source tracks version — refetches after each submit
        |_| async move { list_users().await },
    );

    view! {
        <ActionForm action=update>
            <input type="hidden" name="id" value=user.id />
            <input name="name" value=user.name required />
            <button type="submit" disabled=is_pending>"Save"</button>
            {move || last_result.get().flatten().map(|res| match res {
                Ok(_)  => view! { <span class="ok">"Saved"</span> }.into_any(),
                Err(e) => view! { <span class="err">{e.to_string()}</span> }.into_any(),
            })}
        </ActionForm>
    }
}
```

Anti-pattern — polling `value()` in an `Effect` to trigger refetch:
```rust
// BAD: Effect + Resource.get() causes double-fetch and hydration warnings
Effect::new(move |_| {
    if update.value().get().is_some() {
        // refetch ...  ← use version() as Resource source instead
    }
});
// CORRECT: use action.version() as the Resource source signal
```

### Pattern 3 — Optimistic UI

Render the in-flight input alongside the committed list. `action.input().get()` holds the pending submission. On the next refetch, the server response reconciles.

```rust
#[island]
pub fn TodoList() -> impl IntoView {
    let add = ServerAction::<add_todo>::new();

    let todos = Resource::new(
        move || add.version().get(),
        |_| async move { list_todos().await.unwrap_or_default() },
    );

    view! {
        <ActionForm action=add>
            <input name="text" placeholder="New todo" required />
            <button type="submit">"Add"</button>
        </ActionForm>

        <Transition fallback=|| ()>
            <ul>
                {move || todos.get().unwrap_or_default().unwrap_or_default().into_iter()
                    .map(|t| view! { <li>{t.text}</li> })
                    .collect_view()
                }
                // Optimistic row: shows immediately in the UI while POST is in flight
                {move || add.input().get().map(|i| view! {
                    <li class="pending">{i.text}" (saving...)"</li>
                })}
            </ul>
        </Transition>
    }
}
```

Anti-pattern — showing spinner only and blocking all interaction:
```rust
// BAD: hides the entire list while saving; users cannot see their optimistic update
{move || if add.pending().get() {
    view! { <Spinner /> }.into_any()
} else {
    view! { <TodoList items=... /> }.into_any()
}}
// CORRECT: keep the list visible; append an optimistic row from add.input()
```

### Pattern 4 — Client-Side Validation

Intercept the submit event with `on:submit:capture`, parse the form fields with `MyServerFn::from_event(&ev)`, validate, and only call `ev.prevent_default()` on failure.

```rust
use leptos::prelude::*;
use crate::fns::CreatePost;

#[island]
pub fn NewPostForm() -> impl IntoView {
    let create = ServerAction::<CreatePost>::new();
    let validation_error = RwSignal::new(Option::<String>::None);

    view! {
        <ActionForm
            action=create
            on:submit:capture=move |ev| {
                // Parse form values without submitting
                match CreatePost::from_event(&ev) {
                    Ok(input) => {
                        if input.title.trim().is_empty() {
                            ev.prevent_default();
                            validation_error.set(Some("Title is required".into()));
                        } else {
                            validation_error.set(None);
                        }
                    }
                    Err(_) => {
                        ev.prevent_default();
                        validation_error.set(Some("Invalid form data".into()));
                    }
                }
            }
        >
            <input name="title" placeholder="Post title" />
            <textarea name="body"></textarea>
            <button type="submit" disabled=create.pending()>"Publish"</button>
            {move || validation_error.get().map(|e| view! { <p class="error">{e}</p> })}
        </ActionForm>
    }
}
```

Anti-pattern — `on:submit` (not capture) for validation:
```rust
// BAD: non-capture submit fires after browser validation; may miss cases
view! { <ActionForm action=create on:submit=move |ev| { ... }> }
// CORRECT: use on:submit:capture to intercept before browser default handling
```

### Pattern 5 — MultiActionForm for Independent Submissions

`<MultiActionForm>` allows multiple submissions to be in flight simultaneously. Each submission is tracked independently with its own state.

```rust
#[island]
pub fn BulkDeletePosts(posts: Vec<Post>) -> impl IntoView {
    let delete = Action::<DeletePost, _>::new(|input: &DeletePost| {
        let input = input.clone();
        async move { delete_post(input).await }
    });

    view! {
        <For each=move || posts.clone() key=|p| p.id let:post>
            <div class="post-row">
                <span>{post.title.clone()}</span>
                <MultiActionForm action=delete>
                    <input type="hidden" name="id" value=post.id />
                    <button type="submit">"Delete"</button>
                </MultiActionForm>
            </div>
        </For>
    }
}
```

## Anti-Patterns to Block

- Plain `<form>` with `spawn_local` for server fn calls → use `<ActionForm>` for progressive enhancement.
- `Effect::new` polling `action.value()` to trigger refetch → use `action.version()` as the `Resource` source.
- Showing only a spinner while action is pending, hiding the full list → show optimistic row from `action.input()` instead.
- `on:submit` (non-capture) for client-side validation → use `on:submit:capture`.
- Missing `disabled=action.pending()` on submit button → double-submit risk without JS.
- Using `axum::response::Redirect` instead of `leptos_axum::redirect` in the server fn → only `leptos_axum::redirect` triggers client-side navigation with JS.
- `<ActionForm>` wrapping multiple unrelated forms → each form should have exactly one corresponding `ServerAction`.
- Declaring a form-bearing function as `#[component]` → all examples here are `#[island]`. A form with `ServerAction`, `pending()`, `value()`, `input()`, `Effect::new`, or `on:submit:capture` MUST be `#[island]` (see [[leptos-islands]]).
- Splitting the trigger that opens a modal/sheet form into a separate `#[island]` from the form itself → trigger + open-state + form belong to the same island subtree (see [[leptos-islands]] "Modals, Sheets, Dialogs").

## Verification Hooks

```bash
# Detect spawn_local used for form mutations (should use ActionForm instead)
grep -rn 'spawn_local' src/ | grep -v '// @non-form\|#\[cfg(test\)'

# Detect Effect polling action signals (should use version() as source)
grep -rn -A20 'Effect::new' src/ | grep '\.value()\|\.pending()'

# Detect missing disabled on submit buttons in ActionForm blocks
grep -rn -B5 'type="submit"' src/ | grep -v 'disabled'

# Confirm all ActionForms use ServerAction (not Action<T,_>)
grep -rn 'ActionForm' src/ | grep -v 'ServerAction\|MultiAction'
```

## References

- https://book.leptos.dev/action_forms/action_forms.html (§16.1 ActionForm)
- https://docs.rs/leptos/latest/leptos/struct.ServerAction.html
- https://docs.rs/leptos/latest/leptos/struct.ActionForm.html
- https://docs.rs/leptos/latest/leptos/struct.MultiActionForm.html
- https://book.leptos.dev/server/25_server_functions.html (§15 — server fn redirects)
