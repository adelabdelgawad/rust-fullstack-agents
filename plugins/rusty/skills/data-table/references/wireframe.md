# Page Layout & Design (long form)

Companion to the `data-table` skill §6. Read this before designing a new list page or restyling an existing one.

## 1. Region map

```
┌─────────────────────────────────────────────────────────────────────┐
│ (A) Header — page title + optional subtitle/breadcrumb              │
├─────────────────────────────────────────────────────────────────────┤
│ (B) Controller bar — Search | Refresh Columns Filters … Primary    │
├─────────────────────────────────────────────────────────────────────┤
│ (C) Filter panel — collapsible, hidden by default                   │
├─────────────────────────────────────────────────────────────────────┤
│ (D) Facet strip — Active(123) Inactive(45)                          │
├─────────────────────────────────────────────────────────────────────┤
│ (E) <thead>                                                         │
│ (F) <tbody>                                                         │
│ (G) Bulk action bar (visible only when selection > 0)               │
├─────────────────────────────────────────────────────────────────────┤
│ (H) Footer pagination                                               │
└─────────────────────────────────────────────────────────────────────┘
(I) Sheet/drawer — slides from right       (J) Toast host — top-right (chrome)
```

## 2. Hydration zones

- SSR-only: A, B, C (the panel chrome — but the inputs inside C can be islands), D's outer chrome, H, I/J chrome containers, E (`<thead>`, anchor-based sort links).
- Hydrated: chips inside D, `SearchInput`, filter inputs, the table island that owns selection + row interactions, the bulk bar G, the sheet body, the toast host content.

## 3. Controller bar (B)

```
┌────────────────┬──────────┬──────────┬──────────┬──────────────┬──────────────────┐
│   Search…      │ Refresh  │ Columns  │ Filters  │  ←─ spacer ─→ │  + New Item      │
└────────────────┴──────────┴──────────┴──────────┴──────────────┴──────────────────┘
```

- Order is fixed. Do not insert auxiliary actions between buttons.
- 2–4 are icon-only at < 640 px. Primary action stays full-label.
- A second primary action belongs in the row kebab, not in the controller bar.

## 4. Filter panel (C)

Left → right:

```
[ Scope ▾ ] [ Status ▾ ] [ Bool ⏵ ] [ Owner ▾ ] [ Date range ]               [ Reset ]
```

Cascading scope filters stay adjacent (e.g. Campaign → Batch). Date picker is always last among the filters; Reset is right-aligned.

## 5. Facet strip (D)

```
[ Active (123) ]  [ Inactive (45) ]
```

The selected chip uses the colored variant (`green` for Active, `red` for Inactive, neutral muted for unselected). Counts derive from `FacetCounts` context (Signal-derived; server-authoritative).

## 6. Table grid

| Column                 | Width        | Notes                                         |
|------------------------|--------------|-----------------------------------------------|
| Selection checkbox     | 40 px        | Centered                                      |
| Primary identifier     | grow         | Opens edit sheet on click                     |
| Secondary columns      | content      | Ellipsis past `max-w-[…]`                     |
| Status                 | 120 px       | `status_switch` or read-only `Badge`          |
| Updated / Created at   | 160 px       | Right-aligned `<RelativeTime>`                |
| Actions                | 80 px        | Right-aligned inline icons + kebab            |

Row height defaults to 56 px (48 px compact). Header height 48 px.

## 7. Skeleton, loading overlay, empty, error

- **Skeleton** — first paint only (via `<Transition>` fallback). Same grid + shimmer rectangles in `<td>` slots.
- **Loading overlay** — translucent layer over `<tbody>` while `any_pending == true` for whole-set mutations. Controller bar and pagination stay interactive.
- **Per-row pending** — only the affected row's switch is disabled via `pending_toggle_id`.
- **Empty** — icon + headline + sub-line. Two variants: "first run" (CTA = create) and "no results match" (CTA = reset filters).
- **Error** — `<ErrorBoundary>` fallback (`FriendlyError`) in place of the body. Controller bar remains interactive.

## 8. Bulk action bar (G)

```
┌─────────────────────────────────────────────────────────────────────┐
│  N selected   [Enable] [Disable] [Delete]                  [Clear]  │
└─────────────────────────────────────────────────────────────────────┘
```

- Inside the table island, below `<tbody>`.
- Visibility = `selection.selected_count() > 0`.
- Single destructive variant uses the reserved red.
- Sticky-bottom on long pages is optional but consistent.

## 9. Sheet / drawer (I)

- ~480 px wide desktop, full-width mobile.
- Modes: `Closed` / `Create` / `Edit(id)`.
- Backdrop click + dirty check via `client_confirm_dialog`.
- Sheet footer order (left → right): `[Delete (edit only, destructive)]` … `[Cancel]` `[Save (primary)]`.

## 10. Toast host (J)

- Single mount at chrome layer.
- Fixed top-right, 24 px inset.
- Newest-on-top stack.
- Auto-dismiss: Success 4 s, Warning 6 s, Error 8 s. Hover pauses.
- Success uses `role="status"`; Warning `role="status"`; Error `role="alert"`.

## 11. Reserved palette

| Semantic                   | Color  |
|----------------------------|--------|
| Success / Active           | green  |
| Warning / Pending          | yellow |
| Error / Inactive / Destruct| red    |
| Neutral / Muted            | gray   |

Never use red for a non-destructive action. Always pair color with text — color is never the only status indicator.

## 12. Spacing tokens

- Page outer padding: `px-6 py-4` desktop, `px-3 py-3` mobile.
- Region gap: `gap-4` (16 px).
- Filter panel animate: 150 ms ease-out.

## 13. Responsive thresholds

| Breakpoint   | Behavior                                                                  |
|--------------|---------------------------------------------------------------------------|
| ≥ 1024 px    | Full chrome; all non-hidden columns shown.                               |
| 640–1023 px  | Controller buttons icon-only; date picker stacks below scope; columns may auto-hide. |
| < 640 px     | Filter panel → full-width sheet; pagination → `‹ N / M ›`; rows → card layout if primitive exists. |

## 14. Accessibility minimums

- `<th aria-sort="...">` matches URL state.
- Selection checkbox column has an accessible name ("Select row").
- Filter toggle button has `aria-expanded`.
- Sheet `role="dialog"` + focus trap + restore-focus-on-close.
- Toasts `role="status"` (success/warning), `role="alert"` (error).
- Color is never the only indicator of meaning.
