# Table Island Walkthrough

Companion to the `data-table` skill §8. Expand here when implementing or auditing a table island.

## 1. Context provision order

```rust
provide_context(table_data);                                       // TableData<XRow>
provide_context(selection);                                        // Selection<Id>
provide_context(XCounts { active, inactive });                     // RwSignal<i64> pair
provide_context(FacetCounts { active: ..., inactive: ... });       // Signal-derived
provide_context(FacetRefetch { dispatch: refetch_cb });            // Callback<()>
provide_context(XSheetController { sheet, saved_response });       // controller + RwSignal
```

`FacetCounts` exposes `Signal<i64>`s (read-only). `XCounts` exposes `RwSignal<i64>` for the island itself to write. The two contexts share the same underlying signals — derive one from the other.

## 2. The `XRow` newtype

```rust
#[derive(Clone, Serialize, Deserialize)]
pub struct XRow(pub XDto);

impl Row for XRow {
    type Id = i32;
    fn id(&self) -> i32 { self.0.id }
}
```

Orphan rule prevents `impl Row for XDto`. `TableData<R>` requires `R: Clone + Serialize + DeserializeOwned + Send + Sync + 'static`.

## 3. `refetch_action` recipe

```rust
let refetch_action: Action<(), Result<XListResponse, ServerFnError>> = Action::new(|_: &()| async move {
    #[cfg(target_arch = "wasm32")]
    {
        let search = web_sys::window().unwrap().location().search().unwrap_or_default();
        let params = ListQueryParams::from_search_string(&search);
        get_x_list(params).await
    }
    #[cfg(not(target_arch = "wasm32"))]
    { Err(ServerFnError::ServerError("refetch is wasm-only".into())) }
});

Effect::new(move |_| {
    if let Some(Ok(resp)) = refetch_action.value().get() {
        table_data.set_all(resp.items.into_iter().map(XRow).collect());
        active_count_sig.set(resp.active_count);
        inactive_count_sig.set(resp.inactive_count);
    }
});

let refetch_cb = Callback::new(move |_| { refetch_action.dispatch(()); });
```

Notes:

- Read URL via `web_sys` ONLY on `target_arch = "wasm32"`.
- The Effect MUST NOT mutate `selection`.

## 4. Sort link

```rust
sortable_header_link(href_for_sort_col("name", &query), labels.table.col_name.clone(), refetch_cb)
```

Sequence: `event.preventDefault()` → `History.pushState(null, "", target)` → `refetch_cb`. SSR fallback: anchor href re-renders the page on plain navigation.

## 5. Filter panel

```rust
let filters_visible: RwSignal<bool> = RwSignal::new(false);
// filter_toggle_button(filters_visible)
// when expanded, render facet filter islands + per-entity inputs;
// each input writes to URL via History.pushState + refetch_cb
```

Filter panel order (left → right): Scope → Status → Bool toggles → Owner → Date range → Reset (right-aligned).

## 6. Column toggle

```rust
let hidden_columns: RwSignal<Vec<String>> = RwSignal::new(Vec::new());
// column_toggle_button(toggleable_columns, hidden_columns)
// Gate each cell body:
//   !hidden_columns.with(|h| h.iter().any(|x| x == col_id))
```

Per-user preference; NOT URL-bound.

## 7. Selection

```rust
let visible_ids: StoredValue<Vec<i32>> =
    StoredValue::new(table_data.rows.with_untracked(|rows| rows.iter().map(|r| r.0.id).collect()));

// header: selection_header_checkbox(visible_ids)
// row:    selection_checkbox(row_id, visible_ids)
```

`with_untracked` keeps the checkbox cell free of mutation-driven re-renders.

Selection IS modified, deliberately:

- Successful bulk action → `SelectionPolicy::ClearAll`.
- Successful delete → `SelectionPolicy::RemoveMissing`.
- Filter / sort / pagination / search → never.

## 8. Pending state composition

```rust
let any_pending = Memo::new(move |_| {
    refetch_action.pending().get()
        || bulk_install.pending.get()
        || save_install.pending.get()
        || delete_install.pending.get()
});
table_loading_overlay(any_pending.into())
```

Row-scoped toggles drive `pending_toggle_id: RwSignal<Option<Id>>` only — NOT the overlay.

## 9. Sheet wiring

```rust
let XSheetController { sheet, saved_response } = use_context::<XSheetController>().expect(...);
// open from primary action:
let on_new_click = move |_| sheet.open(Mode::Create);
// open from row click:
let on_row_click = move |id: i32| sheet.open(Mode::Edit(id));
```

The form sheet writes `saved_response.set(Some(resp))` on success. An Effect in the island propagates `resp.active_count`/`resp.inactive_count` into the count signals and pushes `resp.item` into `sheet_saved_dto`, which feeds the save `MutationBinder` with `ReplaceOrAppend` + `Preserve`.
