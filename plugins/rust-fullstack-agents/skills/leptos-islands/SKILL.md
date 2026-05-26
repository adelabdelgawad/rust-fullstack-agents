---
name: leptos-islands
description: Apply Leptos 0.8+ Islands architecture to enterprise SSR applications — admin panels, CRUD systems, PBX/callcenter dashboards, table-heavy management UIs. Auto-triggers when adding `#[island]`/`#[component]`, designing hydration boundaries, building modals/sheets/dialogs/forms, debugging dead buttons or dead inputs, configuring `leptos/experimental-islands`, or sizing WASM. Enforces SSR-first, static-by-default, hydrate-only-the-interactive-ownership-boundary discipline.
---

# Leptos Islands — Enterprise SSR Architecture

This skill is written for SSR-first enterprise applications: admin consoles, CRUD systems, PBX/callcenter dashboards, supervisor panels, reporting UIs, settings pages. Islands are the **correct default** for these apps. The job is not to "decide whether to use islands" — it is to **decide where the hydration boundary goes**.

## Core Mental Model — read this before anything else

In Islands mode (`leptos/experimental-islands` enabled), the two attributes mean fundamentally different things:

| Attribute | Where it runs | Reactivity | Event handlers | WASM cost | When to use |
|---|---|---|---|---|---|
| `#[component]` | **Server only.** Renders HTML, then nothing. | None on client. Signals do not update. | `on:click` / `on:input` **do NOT attach.** | Zero. Not shipped. | Layouts, shells, wrappers, cards, typography, static tables, server-rendered detail panes, page chrome. |
| `#[island]` | Server-renders, then **hydrates on the client.** | Full client reactivity. | Attach and fire. | Ships WASM for this subtree. | Forms, modals, sheets, dropdowns, filters, tabs, accordions, toggles, pagination, row actions, toolbars, search inputs — anything with local interactivity. |

**The single most common bug in this codebase is putting interactive markup (`on:click`, signals, `RwSignal`, dropdowns) inside `#[component]` and expecting it to work.** It will not. Event handlers silently fail to attach. Inputs look fine but never fire `on:input`. Buttons render but do nothing.

**The single correct rule:**

```text
Do NOT hydrate entire pages.
Hydrate only the interactive ownership boundaries.
```

The whole page is `#[component]`. The interactive subtrees inside it are `#[island]`.

## When to Use Islands — corrected guidance

Islands are **ideal** for enterprise SSR apps when:

- Layouts are mostly static (sidebars, headers, page chrome).
- Tables render from server data with server-side sort/filter/pagination.
- Interactivity is localized to specific regions (filters, row actions, sheets).
- Modals/sheets/forms are self-contained ownership trees.
- Hydration boundaries are designed intentionally rather than accidentally.

Examples that **should** use islands:

- ✅ Admin panels
- ✅ CRUD systems (Business Units, Agents, Campaigns, Leads, DNC, …)
- ✅ PBX/callcenter dashboards
- ✅ Supervisor real-time consoles
- ✅ Reporting systems
- ✅ Settings pages
- ✅ Table-heavy enterprise UIs with sheet-based CRUD

The earlier rule of thumb "if most of the page is interactive, skip islands" is **wrong for this codebase**. In a CRUD admin page the *page shell* is static; the interactivity is concentrated in a filter panel, the row action menu, and the create/edit sheet. Each of those is one island. The table body, headers, layout, page title, and surrounding content remain `#[component]` (zero WASM). Total hydrated surface is small even though the page "feels" highly interactive.

Skip islands only when every region of the page is reactive against the same global state and there is no static surface to keep server-only — which is rare in admin tooling.

## Hydration Ownership Boundaries — the load-bearing concept

An **interactive ownership tree** is the set of nodes that share *any* of:

- a signal (`RwSignal`, `Signal`, `Memo`, `Resource`)
- modal/dialog/sheet open-state
- an event handler that mutates shared state
- an input that another node reads
- a derived value that another node uses
- a reactive effect (`Effect::new`)

**Every node in a single ownership tree MUST live inside the same island subtree.**

If you split an ownership tree across an island boundary, the island half hydrates and the `#[component]` half does not — handlers never attach, signals never propagate, and you get the symptoms in the Debugging section below.

### Concrete consequence

Given this interactive flow:

```text
[trigger button] → opens [modal/sheet] → contains [form] → contains [inputs]
                                       → contains [save button] → calls [server action]
                                       → contains [cancel button] → closes modal
```

This is **one ownership tree**. The trigger button shares `open: RwSignal<bool>` with the modal; the form inputs share field signals with the save button; the save button reads form state to call the server action. **All of it lives inside one `#[island]`.**

Do NOT:

- Make the trigger button an `#[island]` and the modal content a `#[component]`.
- Render the modal portal outside the island's ownership using a top-level `<Portal>` that escapes the island subtree.
- Hoist the form into a sibling island and the buttons into the parent.
- Split a tabbed sheet so each tab is a separate island that owns one signal each — the tabs need to coordinate.

## Modals, Sheets, Dialogs, Drawers, Popovers

These are the most common place ownership gets accidentally split. The rule:

> **The trigger, the open-state, the modal/sheet content, the form, the inputs, and the action buttons belong to the SAME island subtree.**

### Broken pattern — DO NOT do this

```rust
// BROKEN — trigger is hydrated, modal content is not
#[island]
pub fn OpenSheetButton(open: RwSignal<bool>) -> impl IntoView {
    view! { <button on:click=move |_| open.set(true)>"New Business Unit"</button> }
}

#[component] // ← STATIC. Inputs and buttons inside will NOT work.
pub fn BusinessUnitSheetContent(open: RwSignal<bool>) -> impl IntoView {
    let name = RwSignal::new(String::new()); // never reactive
    view! {
        <Sheet open=open>
            <input on:input=move |ev| name.set(event_target_value(&ev)) /> // dead
            <button on:click=move |_| { /* save */ }>"Save"</button>      // dead
        </Sheet>
    }
}
```

Symptoms: sheet opens, inputs render, typing does nothing, Save does nothing, console may show no error at all.

### Correct pattern — one island owns the whole flow

```rust
#[island]
pub fn BusinessUnitSheetIsland(initial: Option<BusinessUnit>) -> impl IntoView {
    let open = RwSignal::new(false);
    let name = RwSignal::new(initial.as_ref().map(|b| b.name.clone()).unwrap_or_default());
    let save = ServerAction::<UpsertBusinessUnit>::new();

    view! {
        <button on:click=move |_| open.set(true)>"New Business Unit"</button>
        <Sheet open=open on_close=move || open.set(false)>
            <ActionForm action=save>
                <input
                    name="name"
                    prop:value=move || name.get()
                    on:input=move |ev| name.set(event_target_value(&ev))
                />
                <button type="button" on:click=move |_| open.set(false)>"Cancel"</button>
                <button type="submit" disabled=move || save.pending().get()>"Save"</button>
            </ActionForm>
        </Sheet>
    }
}
```

The island encapsulates: trigger, open-state, form state, both action buttons, the submit pathway. The page calls `<BusinessUnitSheetIsland />` from its `#[component]` shell and that is the entire hydration boundary for this flow.

### Portals

If a modal renders into a portal root (`document.body`), Leptos still tracks ownership through the reactive system — but **only if the portal is created from inside an island's render tree**. Calling `<Portal>` from a `#[component]` will render the portal contents server-side as static HTML and lose interactivity. Keep portals inside the island.

## Interactive Ownership Tree — first-class architectural rule

Before writing the first line of a feature, sketch the ownership tree on paper. One island per ownership tree, no more, no fewer.

Common ownership trees in this codebase:

| Tree | Belongs to one island |
|---|---|
| Filter panel (search + selects + reset) | `FilterPanelIsland` |
| Create/edit sheet (trigger + form + buttons) | `<Entity>SheetIsland` |
| Row action menu (button + menu + per-item handler) | `RowActionsIsland` (or per-row island) |
| Bulk action bar (selection state + actions) | `BulkActionBarIsland` |
| Pagination control (page state + buttons + size selector) | `PaginationIsland` (often combined with filters) |
| Live presence/status pill that subscribes to SSE | `<Feature>StatusIsland` |
| Tabs that swap server-rendered panes | `TabsIsland` (panes can be children passed in) |

**One subtle case: per-row islands.** If each row has a small toggle or menu and rows are server-rendered from a paginated table, the row interactivity goes inside a row-level island (`<RowActionsIsland row=...>`) and the surrounding `<tbody>` / `<tr>` chrome stays in `#[component]`. The table is not one big island.

## Children passed into islands are server-rendered

Children passed into an `#[island]` via `Children` / `ChildrenFn` are serialized as static HTML on the server and inserted into the island shell. **They do not hydrate.** Use this deliberately:

```rust
#[island]
pub fn Tabs(labels: Vec<String>, children: Children) -> impl IntoView {
    let active = RwSignal::new(0usize);
    view! {
        <nav>
            {labels.into_iter().enumerate().map(|(i, label)| view! {
                <button class:active=move || active.get() == i
                        on:click=move |_| active.set(i)>{label}</button>
            }).collect_view()}
        </nav>
        <div class="tab-panels">{children()}</div>
    }
}

// Usage from a #[component]:
view! {
    <Tabs labels=vec!["Overview".into(), "Members".into()]>
        <OverviewPane data=overview />     // #[component], static, fine
        <MembersPane  data=members />      // #[component], static, fine
    </Tabs>
}
```

If a child needs to be interactive, it must itself be an `#[island]`:

```rust
view! {
    <Tabs labels=vec!["Settings".into()]>
        <SettingsFormIsland initial=settings />   // ← #[island], hydrates independently
    </Tabs>
}
```

## SSR-First Guidance — what goes where

Use `#[component]` (server-only, zero WASM) for:

- Page handlers and page shells
- Layouts (`AppLayout`, `AdminLayout`, sidebars, headers, breadcrumbs)
- Cards, wrappers, containers, panels
- Typography: headings, labels, descriptions, helper text
- Static tables (server-side paginated; rows are rendered HTML)
- Static detail panes / read-only views
- Empty states, loading skeletons rendered server-side
- Read-only badges, status pills whose value is fixed for the request
- Navigation menus (anchor tags, no client routing)

Use `#[island]` for:

- Forms (every form is at least one island)
- Modals, sheets, drawers, dialogs, popovers
- Dropdowns and select menus
- Filter panels and search inputs
- Tabs, accordions, collapsibles (when they swap client-side)
- Toggle switches, checkboxes that drive client state
- Pagination controls
- Row actions and bulk action bars
- Live-updating status indicators (SSE-subscribed)
- Toolbars containing any of the above
- Any tree containing a signal or `on:` handler

## Cargo / Features

```toml
[dependencies]
leptos        = { version = "0.8", features = ["experimental-islands"] }
leptos_router = { version = "0.8", features = ["experimental-islands"] }

[features]
ssr     = ["leptos/ssr",     "leptos_router/ssr",     "leptos/experimental-islands", "leptos_router/experimental-islands"]
hydrate = ["leptos/hydrate", "leptos_router/hydrate", "leptos/experimental-islands", "leptos_router/experimental-islands"]
```

`experimental-islands` MUST be on **both** `ssr` and `hydrate` feature sets — otherwise the server and client disagree on what is an island and hydration mismatches silently.

## Islands-Router (0.8+)

Leptos 0.8 ships an islands-aware router. With it, in-app navigation does not full-reload the page; instead it re-fetches the new server-rendered HTML and re-hydrates the new island instances. Without it, every link is a full page load. Always enable `experimental-islands` on `leptos_router` alongside `leptos`.

The router component name and surface area are still stabilizing — consult the current 0.8 examples in `leptos-rs/leptos/examples/` for the exact import. Pattern is: standard `<Router>` / `<Routes>` JSX with the feature flag flipping internals to islands-mode navigation.

## WASM Bundle Discipline

Each `#[island]` adds to the hydrated surface. Goals:

- Keep islands **small and leaf-shaped**. An island that itself contains other islands is fine, but an island that renders a giant component tree pulls all that into WASM.
- Push static content into `Children` passed into islands rather than rendering it inside the island body.
- Prefer **per-feature islands** (`BusinessUnitSheetIsland`, `AgentFilterPanelIsland`) over **per-page mega-islands** (`BusinessUnitPageIsland` would be an anti-pattern — see below).
- Measure with `ls -lh target/site/pkg/*.wasm` after `cargo leptos build --release`. Islands work; the question is which ones, not whether.

## Anti-Patterns — block on sight

### Anti-pattern 1 — entire page as one island

```rust
// BAD
#[island]
pub fn BusinessUnitsPageIsland() -> impl IntoView { /* table + filters + sheet + ... */ }
```

This recreates the React full-hydration model: every byte of the page is in WASM, SSR is wasted, and you lose every benefit of islands. **Pages are `#[component]`.** Interactive subtrees are `#[island]`.

### Anti-pattern 2 — split modal / sheet ownership

```rust
// BAD
#[island]    fn OpenButton() { ... }       // hydrates
#[component] fn ModalContent() { ... }     // does NOT hydrate; inputs and buttons are dead
```

See the Modal/Sheet section. Trigger + content + form + buttons live in one island.

### Anti-pattern 3 — interactive component declared as `#[component]`

```rust
// BAD — looks fine, does nothing
#[component]
pub fn SearchInput(value: RwSignal<String>) -> impl IntoView {
    view! { <input on:input=move |ev| value.set(event_target_value(&ev)) /> }
}
```

`on:input` does not attach. `value` updates from the parent will render server-side but client-side typing does nothing. If the component has any `on:`, any signal mutation, or owns any reactive state — it must be `#[island]`.

### Anti-pattern 4 — portal/modal escaping island ownership

```rust
// BAD — portal rendered from a #[component] context
#[component]
pub fn PageShell(children: Children) -> impl IntoView {
    view! {
        <main>{children()}</main>
        <Portal>{/* modal root */}</Portal>   // ← static, no hydration
    }
}
```

If the portal needs interactive content, mount it from inside the island that owns the modal state, not from the page shell.

### Anti-pattern 5 — sibling islands that share signals through props

```rust
// BAD
#[island] fn FilterIsland(query: RwSignal<String>) { ... }
#[island] fn ResultsIsland(query: RwSignal<String>) { ... }
// Each island hydrates separately. Sharing a RwSignal across island boundaries
// is not the same as sharing it within a single ownership tree — the two
// hydrate from independent island instances and the signal is not the bridge
// you think it is.
```

If two pieces of UI must react to the same source-of-truth signal, they belong in the same island. Use URL query state (the data-table pattern in CLAUDE.md) for cross-island coordination, not raw shared signals.

### Anti-pattern 6 — marking purely static UI as `#[island]`

```rust
// BAD — wastes WASM bytes on something that has no interactivity
#[island]
pub fn StaticInfoCard(title: String, body: String) -> impl IntoView { /* ... */ }
```

Use `#[component]`. The cost of an island is paid even if the island never calls a signal.

## Debugging Hydration Failures

When something is "dead" — buttons that render but don't click, inputs that type but don't update, modals that open but whose internals don't work, interactions that only start working after a random unrelated click — the cause is almost always an ownership-boundary mistake.

### Diagnostic checklist

1. **Is the dead element inside a `#[component]` that contains an `on:`, a signal, or a reactive read?** → That component must be `#[island]`. This is ~70% of cases.
2. **Is the dead element inside `Children` passed to an `#[island]`?** → Children are server-rendered and static. Either pull the interactivity into the parent island, or make the child its own `#[island]`.
3. **Is the dead element inside a portal mounted from a `#[component]`?** → Move the portal inside an island.
4. **Are two interactive nodes in sibling islands trying to share a signal?** → They are not actually sharing — move them into the same island, or coordinate via URL state / server fns.
5. **Does the browser console show a hydration mismatch warning?** → SSR and client rendered different HTML. Common cause: `experimental-islands` missing from one of the `ssr` / `hydrate` feature sets, or random/time-based content rendered without `Suspense`.
6. **Does interaction "wake up" after clicking somewhere else first?** → Classic sign that a different island's hydration was deferred and your click triggered a routing/hydration event that re-evaluated the page. The actually-broken element is still in a `#[component]` ownership context.

### Temporary instrumentation

Drop these into the suspect island to confirm hydration is happening (or not):

```rust
#[island]
pub fn SuspectIsland(/* ... */) -> impl IntoView {
    Effect::new(move |_| {
        leptos::logging::log!("SuspectIsland hydrated");
    });

    let count = RwSignal::new(0);
    Effect::new(move |_| {
        leptos::logging::log!("count is now {}", count.get());
    });

    view! {
        <button on:click=move |_| {
            leptos::logging::log!("clicked");
            count.update(|n| *n += 1);
        }>
            "Click ("{count}")"
        </button>
    }
}
```

If "hydrated" never logs → the island never hydrated; check that it's actually `#[island]` and that `experimental-islands` is on both feature sets.

If "hydrated" logs but "clicked" never does → the button is rendering server-side HTML inside a non-hydrating parent. Walk up the tree until you find the offending `#[component]`-with-interactivity boundary.

If "clicked" logs but `count.get()` never changes downstream → the consumer of `count` is across an island boundary; pull it inside.

Remove the logging before committing.

## Review Checklist

Before opening a PR that adds or modifies a page:

- [ ] The page handler / page function is `#[component]` (not `#[island]`).
- [ ] Each interactive ownership tree is exactly one `#[island]`.
- [ ] Triggers, modal/sheet content, forms, inputs, and action buttons that belong to one flow live in the same island.
- [ ] No `#[component]` in the diff contains `on:click`, `on:input`, `RwSignal::new`, `Effect::new`, or `ServerAction::<…>::new()`.
- [ ] No `#[island]` exists purely to render static content.
- [ ] Portals are mounted from inside islands, not from page shells.
- [ ] Children of islands are static or themselves islands — never silently expected to hydrate.
- [ ] `experimental-islands` is in both `ssr` and `hydrate` feature sets.

## Verification Hooks

```bash
# experimental-islands must be in both ssr and hydrate feature sets
grep -nE 'experimental-islands' Cargo.toml src/crates/web-app/Cargo.toml

# Find #[component]s that smell interactive — top source of dead-button bugs
grep -rnE '#\[component\]' src/crates/web-app/src \
  | cut -d: -f1 \
  | xargs -I{} sh -c 'grep -lE "on:click|on:input|RwSignal::new|Effect::new|ServerAction::" "{}" && echo "  ↑ possibly should be #[island]: {}"'

# Island vs component ratio (sanity, not a hard target)
echo "Islands:";    grep -rnE '#\[island\]'    src/crates/web-app/src | wc -l
echo "Components:"; grep -rnE '#\[component\]' src/crates/web-app/src | wc -l

# WASM size after release build
ls -lh target/site/pkg/*.wasm 2>/dev/null || echo "build first: cargo leptos build --release"
```

## References

- https://book.leptos.dev/islands/ — official Islands chapter
- https://github.com/leptos-rs/leptos/tree/main/examples/islands — minimal working example
- https://github.com/leptos-rs/leptos/tree/main/examples/islands_router — 0.8 islands-router example
- https://docs.rs/leptos/latest/leptos/attr.island.html — `#[island]` attribute reference
- https://leptos.dev/blog/islands-in-leptos-08/ — 0.8 islands-router announcement
