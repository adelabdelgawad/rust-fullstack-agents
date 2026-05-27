# Label Bundle Walkthrough

Companion to the `data-table` skill §10. Expand here when building or auditing the bundle.

## 1. Why a bundle and not raw translation calls

Hydrated islands run on the client. The translation/language context typically lives on the server only (`#[cfg(feature = "ssr")]`). Calling `ctx.t("key")` inside an island either fails to compile in the hydrate build or silently differs between SSR and CSR, producing hydration mismatches. The bundle carries every label across the boundary as a serializable struct.

## 2. Bundle composition

```rust
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct XLabelBundle {
    pub table:       TableLabels,           // column headers, status, search placeholder
    pub controller:  TableControllerLabels, // refresh, columns, filters
    pub crud:        CrudLabels,            // create/edit/save/cancel/delete
    pub sheet:       SheetLabels,           // sheet titles + unsaved-changes copy
    pub bulk:        BulkActionLabels,      // enable/disable/confirm
    pub toggle:      ToggleConfirmLabels,   // activate/deactivate confirm copy
    pub domain:      XDomainLabels,         // entity-specific
    pub form:        XFormLabels,           // entity-specific
}
```

Shared sub-bundles live in a `labels` module of the shared primitives crate. Entity-specific sub-bundles live alongside the page.

## 3. Constructors

```rust
impl XLabelBundle {
    pub fn from_translator(t: &impl Translator) -> Self { /* ... */ }

    #[cfg(feature = "ssr")]
    pub fn from_lang(ctx: &LanguageContext) -> Self {
        Self::from_translator(ctx)
    }
}
```

`from_lang` is SSR-gated. `from_translator` takes any `Translator` so unit tests construct bundles from a fake key→value map.

## 4. Usage at the page

```rust
let labels = XLabelBundle::from_lang(&use_context::<LanguageContext>().unwrap());
view! { <XTableIsland labels=labels initial=initial active_count=ac inactive_count=ic /> }
```

The bundle is constructed ONCE in the page's content sub-component and passed to the island as a prop. It is NOT placed into context — each island that needs labels takes its own prop. This keeps the hydration boundary explicit and reviewable.

## 5. The `Label` newtype

```rust
pub type Label = std::sync::Arc<str>;
```

Workspace `serde` `rc` feature MUST be enabled:

```toml
serde = { version = "1", features = ["derive", "rc"] }
```

`Arc<str>` makes clones cheap — relevant for `<For>` row rendering where the same label appears in every row.

## 6. Shared sub-bundle shapes

```rust
pub struct TableLabels {
    pub item_name:          Label, // singular
    pub item_name_plural:   Label, // plural
    pub search_placeholder: Label,
    pub status_active:      Label,
    pub status_inactive:    Label,
    pub no_results:         Label,
    pub no_records:         Label,
    pub col_id:             Label,
    pub col_name:           Label,
    // …
}

pub struct TableControllerLabels { pub refresh: Label, pub columns: Label, pub filters: Label, pub reset: Label }

pub struct CrudLabels { pub create: Label, pub edit: Label, pub save: Label, pub cancel: Label, pub delete: Label, pub close: Label }

pub struct SheetLabels {
    pub create_title:          Label,
    pub edit_title:            Label,
    pub unsaved_changes_title: Label,
    pub unsaved_changes_body:  Label,
    pub discard:               Label,
    pub keep_editing:          Label,
}

pub struct BulkActionLabels { pub enable: Label, pub disable: Label, pub confirm: Label, pub clear: Label, pub n_selected: Label }

pub struct ToggleConfirmLabels {
    pub activate_title:   Label,
    pub activate_body:    Label,
    pub deactivate_title: Label,
    pub deactivate_body:  Label,
    pub confirm:          Label,
    pub cancel:           Label,
}
```

## 7. Tests (per bundle)

```rust
#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    struct MockMap(HashMap<&'static str, &'static str>);
    impl Translator for MockMap {
        fn t(&self, key: &str) -> std::sync::Arc<str> {
            self.0.get(key).copied().unwrap_or(key).into()
        }
    }

    fn fixture() -> MockMap {
        let mut m = HashMap::new();
        m.insert("x.search_placeholder", "Search…");
        m.insert("x.create",             "Create");
        // … seed every key the bundle reads
        MockMap(m)
    }

    #[test]
    fn non_empty() {
        let b = XLabelBundle::from_translator(&fixture());
        assert!(!b.table.search_placeholder.is_empty());
        // … assert each sub-bundle field
    }

    #[test]
    fn round_trip() {
        let b = XLabelBundle::from_translator(&fixture());
        let json = serde_json::to_string(&b).unwrap();
        let de: XLabelBundle = serde_json::from_str(&json).unwrap();
        assert_eq!(b, de);
    }
}
```

## 8. Anti-patterns

- `ctx.t("...")` inside an `#[island]` body.
- Passing individual labels as separate props.
- Storing the bundle in context (use an explicit prop).
- Mutating a label after construction (`Label` is `Arc<str>` — not meant to be mutated).
- Using `String` instead of `Label` (defeats cheap-clone benefit; row rendering allocates).
- Missing the `serde` `rc` feature.
