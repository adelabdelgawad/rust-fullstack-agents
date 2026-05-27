---
description: Build, refit, or audit a canonical Leptos data-table page — invokes the `data-table` skill and chains the standard codebase-scanning + patterns-compliance + hydration-discipline reviews.
argument-hint: "[new|refit|audit] <entity>"
---

# /rusty:datatable

## Purpose

Single entry point for every interaction with a data-table list page. Loads the `data-table` skill (which contains the layout/design, owner model, hydration boundary, island contract, mutation reconciliation, label bundle, and DTO contract) and routes the request to the right downstream agent / review chain.

Invokable as: `/rusty:datatable …`. (Plugin commands always namespace as `/<plugin>:<command>`; this file lives at `commands/datatable.md` inside the `rusty` plugin.)

## Usage

```
/rusty:datatable                       # show this help
/rusty:datatable new       <entity>    # scaffold a fresh canonical table page for <entity>
/rusty:datatable refit     <entity>    # migrate an existing list page to the canonical shape
/rusty:datatable audit     [<entity>]  # run verification hooks across all pages, or one entity if given
/rusty:datatable layout    [<entity>]  # produce a layout/wireframe review pass only
/rusty:datatable mutations <entity>    # focus on MutationBinder installs + DTO/FacetCounts shape
/rusty:datatable labels    <entity>    # focus on the LabelBundle + hydration-boundary copy
```

## What it does

1. **Load `data-table` skill.** Auto-loads `references/canonical-architecture.md`, `references/wireframe.md`, `references/island.md`, `references/mutations.md`, `references/labels.md`, `references/server-fns.md` on demand.
2. **Run codebase scan** (`rust-codebase-scanning`) if not already cached for the session, so generated code matches the project's existing style.
3. **Route to subcommand**:
   - `new` → invoke the project's table-page generator agent (e.g. `agents/generate/leptos-data-table`) primed with the canonical contract.
   - `refit` → diff the existing page against §6/§8/§9 of the skill, then propose a minimal-diff migration.
   - `audit` → run the §13 verification hooks across the repo (or the entity's files when scoped); report each failure as `path:line: <severity>: <problem>. <fix>.`.
   - `layout` → run §13.5 layout hooks + §6 design checklist.
   - `mutations` → run §13.2 mutation hooks + cross-check ReconcileStrategy/SelectionPolicy with §9.
   - `labels` → run §13.4 label-bundle hooks + check `Label = Arc<str>` and `serde "rc"` feature.
4. **Chain reviewers**: `review/patterns-compliance` → `review/hydration` → `quality-gates`.
5. **Report**: punch-list of findings (anti-patterns, missing hooks, layout deviations) and concrete fix locations.

## Examples

```
/rusty:datatable new lead_sources
/rusty:datatable refit business_units
/rusty:datatable audit
/rusty:datatable mutations agents
```

## What the skill enforces

- The four-owner state model (URL / Server / TableData / Selection).
- Island-owned reactive state; page-owned Resource.
- Mandatory `History.pushState + refetch_action` pairing for sort/filter/pagination.
- Hydration boundary: `#[component]` page + `#[island]` table/sheet; single `ToastHost` mount at chrome.
- Page chrome layout: header → controller bar → filter panel → facet strip → table grid → bulk action bar → footer pagination.
- Reserved status palette (green / yellow / red); destructive variants always red.
- `MutationBinder` discipline: four installs per page; `ReconcileStrategy` + `SelectionPolicy` matrices.
- `FacetCounts` impl on every mutation response; canonical DTO shape with `#[serde(rename_all = "camelCase")]` + `PartialEq` + `Clone` + `Debug`.
- `Label` is `Arc<str>`; serde `rc` feature on; bundle has a serde-json round-trip test.
- Anti-patterns: no `router.refresh()`, no optimistic UI, no `<Suspense>` for paginated tables, no `unwrap()` in production paths, no `#[allow(...)]`, no translation context call inside an `#[island]`.

## References

- Skill: `rusty/skills/data-table/SKILL.md`
- Long-form companions: `rusty/skills/data-table/references/*.md`
- Related skills: `leptos-islands`, `leptos-hydration-discipline`, `leptos-server-fn`, `leptos-data-loading`, `leptos-action-form`, `dto-domain`, `sqlx-query`, `quality-gates`.
