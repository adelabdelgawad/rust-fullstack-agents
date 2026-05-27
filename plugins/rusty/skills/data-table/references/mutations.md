# Mutation Reconciliation Walkthrough

Companion to the `data-table` skill §9. Expand here when wiring `MutationBinder` installs or auditing flow correctness.

## 1. Cardinal rule

Mutations reconcile from the **mutation response payload alone**. NEVER refetch on toggle/edit/delete. NEVER apply optimistic UI. The mutation response carries the full updated DTO + canonical facet counts; the binder writes both into the store.

## 2. The four installs

```rust
let bulk_install = MutationBinder::new(table_data, selection)
    .source(action_bulk_set_active.into())
    .reconcile(ReconcileStrategy::BulkPatch)
    .selection(SelectionPolicy::ClearAll)
    .with_success_toast(|resp: &XBulkSetActiveResponse| { /* Success or Warning if skipped_ids non-empty */ })
    .with_error_toast(default_error_toast)
    .install();

let toggle_install = MutationBinder::new(table_data, selection)
    .source(action_update_active.into())
    .reconcile(ReconcileStrategy::ReplaceById)
    .selection(SelectionPolicy::Preserve)
    .with_success_toast(|_| None)         // toggles toast on a per-row basis from the dialog instead
    .with_error_toast(default_error_toast)
    .install();

let save_install = MutationBinder::new(table_data, selection)
    .source(SavedSignalSource::new(sheet_saved_dto).into())
    .reconcile(ReconcileStrategy::ReplaceOrAppend)
    .selection(SelectionPolicy::Preserve)
    .with_success_toast(|dto: &XDto| { /* "Saved" */ })
    .with_error_toast(default_error_toast)
    .install();

let delete_install = MutationBinder::new(table_data, selection)
    .source(action_delete.into())
    .reconcile(ReconcileStrategy::RemoveById)
    .selection(SelectionPolicy::RemoveMissing)
    .with_success_toast(|_| { /* "Deleted" */ })
    .with_error_toast(default_error_toast)
    .install();
```

## 3. Toggle confirmation flow

1. User clicks the row's `status_switch`.
2. `toggle_switch_cell`'s `on_click`: early-return if `pending_toggle_id == Some(row_id)`; set `pending_row_id` (StoredValue), `pending_new_val`, `confirm_open=true`.
3. `client_confirm_dialog` opens — title/message from `pick_toggle_copy(&labels, new_val)`.
4. Confirm: `pending_toggle_id.set(Some(row_id))`; `action_update_active.dispatch((row_id, new_val))`; `confirm_open.set(false)`.
5. Action body calls `update_x(id, UpdateRequest { is_active: Some(new_val), .. })`; writes facet counts.
6. `MutationBinder` reconciles via `ReplaceById` + `Preserve`.
7. Effect on `action_update_active.value()` clears `pending_toggle_id` on BOTH Ok and Err.

## 4. Sheet save flow

```rust
Effect::new(move |_| {
    if let Some(resp) = saved_response.get() {
        active_count_sig.set(resp.active_count);
        inactive_count_sig.set(resp.inactive_count);
        sheet_saved_dto.set(Some(resp.item));
    }
});
```

The sheet binder watches `sheet_saved_dto` via `SavedSignalSource` with `ReplaceOrAppend` + `Preserve`. `ReplaceById` would silently no-op on create.

## 5. Delete flow

```rust
let action_delete: Action<i32, Result<i32, ServerFnError>> = Action::new(move |id: &i32| {
    let id = *id;
    async move {
        let resp = delete_x(id).await?;
        active_count_sig.set(resp.active_count);
        inactive_count_sig.set(resp.inactive_count);
        Ok(resp.id)
    }
});
```

Returning the id (not the full response) lets `MutationBinder`'s `PartialEq` constraint match cheaply. Facet counts are written as a side effect inside the async body BEFORE the id is returned.

## 6. Toast semantics

| Level | Color | Used for |
|---|---|---|
| `Success` | green | "Saved", "N rows updated" |
| `Warning` | yellow | partial-success (bulk with skipped system rows) |
| `Error` | red | validation, conflict, transport, unauthorized |

Error-toast titles are **label-independent** stable string keys so the toast renders even if the bundle is missing: `"Validation failed"`, `"Unauthorized"`, `"Not found"`, `"Conflict"`, `"Request failed"`, `"An error occurred"`.

The bulk binder's success toast emits Success when all requested ids updated; Warning with `partial_update_description` when some ids were skipped.

## 7. Pending-state composition

```rust
let any_pending = Memo::new(move |_| {
    refetch_action.pending().get()
        || bulk_install.pending.get()
        || save_install.pending.get()
        || delete_install.pending.get()
});
table_loading_overlay(any_pending.into())
```

Row-scoped toggles drive `pending_toggle_id` only.

## 8. Concurrency

- Last successful mutation response wins. No optimistic merge.
- Two parallel toggles on different rows reconcile independently.
- A user-triggered refetch supersedes in-flight mutations for the row store only; counts reconcile from whichever response lands last.
- Bulk actions are atomic on the server.
