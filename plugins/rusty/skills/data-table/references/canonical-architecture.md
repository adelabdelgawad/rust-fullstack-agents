# Canonical Data-Table Architecture (long form)

Companion to the top-level `data-table` skill. Read this once when bootstrapping a new project or onboarding an engineer to the table pattern. The `SKILL.md` is the enforcement surface; this doc is the explainer.

## 1. The four owners (recap)

A canonical data-table page assigns state to exactly four owners:

- **URL** — filters, search, sort, pagination, facet selections. Survives navigation/refresh/deep-link.
- **Server** — entity rows + facet counts. Authoritative across requests.
- **`TableData<XRow>`** — rendered rows for the current page. Island lifetime; preserved across filter/sort.
- **`Selection<Id>`** — user-selected ids (intent). Island lifetime; survives filter/sort/pagination.

No piece of state has two owners. Counts live ONLY on the server (and on the snapshot in the URL response). Selection lives ONLY in `Selection<Id>`. URL params live ONLY in the URL. When state seems to want two owners, that is the bug — find the single owner and read from it.

## 2. Reactive-ownership rule

> **The island owns all client-side reactive state. The SSR page owns request-scoped Resources only.**

Concretely:

- `RwSignal`, `Action`, `Effect`, `Memo`, `Callback` — island-owned. The SSR page does not create them.
- `Resource` — page-owned. The island does NOT subscribe to a Resource via context. The page resolves the Resource and hands the resolved value to the island as a prop.
- The island MAY create a local `Action` that wraps the same server fn the page Resource called (this is `refetch_action`) but does NOT consume the page Resource.

This rule is what keeps the hydration boundary serializable and free of runtime-only types crossing it.

## 3. Concurrency expectations

- **Last successful mutation response wins.** There are no optimistic merge semantics. If two toggles race on the same row, the second response's DTO is the truth.
- **Mutations are independent across rows.** Two different rows toggled in parallel each drive their own `pending_toggle_id` and reconcile independently via `ReplaceById`.
- **A user-triggered refetch supersedes in-flight mutations only for the row store.** Selection and facet count signals reconcile from whichever response (refetch or mutation) lands last. Counts are server-authoritative on every response — there is no client-side counter arithmetic.
- **Bulk actions are atomic on the server.** The `BulkSetActiveResponse` carries `updated: Vec<Dto>` + `skipped_ids: Vec<Id>`; the client never partial-applies.

## 4. URL contract

Reserved params:

- `page` (i64, default 1) — pagination page index, 1-based.
- `per_page` (i64, default 25) — page size.
- `search` (String) — free-text filter.
- `sort_by` (String) — sort column key.
- `sort_dir` (`asc`/`desc`) — sort direction; malformed values fall back to `None`.

Per-entity:

- `is_active` (or `is_enabled` per entity) — status facet.
- Entity-specific filters in declared order.

**Canonical ordering** when building base URLs: `per_page`, `search`, `sort_by`, `sort_dir`, then entity filters. `page` is excluded so pagination appends `&page=N` cleanly.

**Update semantics**:

- Sort / filter / pagination clicks update the URL via `History.pushState` AND dispatch the island's local `refetch_action`. They do NOT trigger a router navigation or a document reload.
- Search is debounced inside `SearchInput` and writes on commit.
- Mutations do NOT touch the URL.

> **The pushState + refetch pairing is mandatory.** `History.pushState` alone updates the URL but does NOT invalidate the page's SSR-owned `Resource` in islands mode — the Resource lives in the SSR render scope, not in the hydrated island. Removing the refetch callback to "simplify" the click handler will silently leave the table body stale until a real navigation.

## 5. Why a separate refetch action and not the page Resource

`Resource` lives in the SSR scope. Hydrated islands cannot directly subscribe to a Resource created by the page component. That's why initial data crosses the boundary as a `Vec<Dto>` prop and the island owns its own `Action` for subsequent fetches. Mixing these two paradigms (passing Resources via context, hydrating something that reads them) is the single largest source of hydration mismatches.

## 6. Known limitations + future evolution

- **`History.pushState + manual refetch` is pragmatic, not principled.** It is the right solution given Leptos 0.8 islands mode does not invalidate SSR Resources on URL change. When a proper island-aware router invalidation primitive ships, revisit.
- **No client-side ordering.** If the server changes its `ORDER BY` between a create and the next refetch, the new row may "jump" position. If a future feature needs stable client-side ordering, add it as an explicit DTO field (e.g. a server-stamped `sort_token`).
- **`Action` does not natively dedupe identical dispatches.** Two clicks of the same toggle within ~50 ms can fire two requests. The row-local `pending_toggle_id` guard prevents this for toggles; bulk actions are guarded by `selection.selected_count() > 0` becoming false on `ClearAll`; the search input is debounced inside `SearchInput`. New mutation paths must add an equivalent guard.

## 7. Cross-document index

- Layout & design walkthrough: [`wireframe.md`](wireframe.md)
- Island contract: [`island.md`](island.md)
- Mutation reconciliation: [`mutations.md`](mutations.md)
- Label bundle: [`labels.md`](labels.md)
- Server fns + DTO contract: [`server-fns.md`](server-fns.md)
