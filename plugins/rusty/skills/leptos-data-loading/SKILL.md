---
name: leptos-data-loading
description: Load async data in Leptos using Resource, LocalResource, Suspense, and Transition with correct SSR streaming modes. Auto-triggers when adding data fetching, Suspense/Transition wrappers, or choosing between SSR streaming strategies.
---

# Leptos Data Loading

## When to Use

Invoke before:
- Adding a `Resource` or `LocalResource` to a component.
- Wrapping async data in `<Suspense>` or `<Transition>`.
- Choosing an SSR mode (`OutOfOrder`, `InOrder`, `Async`, `PartiallyBlocked`).
- Converting a `create_resource` call (0.6-) to the 0.7+ `Resource::new` API.
- Debugging double-fetch, hydration warnings, or missing SSR data.

## Core Patterns

### Pattern 1 — Resource::new (Standard SSR-Streamed)

Two-fn signature: first fn is the tracked reactive source; second fn is the async fetcher (untracked — must not read signals directly).

```rust
use leptos::prelude::*;

#[component]
pub fn UserProfile(user_id: ReadSignal<i64>) -> impl IntoView {
    // Source fn is reactive: reruns when user_id changes
    // Fetcher fn is async: called with the snapshot value
    let user = Resource::new(
        move || user_id.get(),
        |id| async move { fetch_user(id).await },
    );

    view! {
        <Suspense fallback=|| view! { <p>"Loading..."</p> }>
            {move || user.get().map(|u| match u {
                Ok(u)  => view! { <h1>{u.name}</h1> }.into_any(),
                Err(e) => view! { <p class="error">{e.to_string()}</p> }.into_any(),
            })}
        </Suspense>
    }
}
```

Anti-pattern — reading `Resource` from inside `Effect::new`:
```rust
// BAD: triggers double-fetch (Resource already fetches); also emits hydration warning
Effect::new(move |_| {
    if let Some(Ok(u)) = user.get() {   // ← do NOT read Resource in Effect
        set_title(u.name);
    }
});
// CORRECT: read the resource directly inside a reactive closure in view!
// or use Memo to derive a value from the resource
```

### Pattern 2 — Resource::new_blocking (SEO-Critical Data)

Waits for resolution before flushing any HTML. Blocks the entire response stream. Use ONLY for above-the-fold SEO content: page title, Open Graph meta tags.

```rust
#[component]
pub fn ArticlePage(slug: ReadSignal<String>) -> impl IntoView {
    // Blocks HTML flush until resolved — use only for SEO-critical head data
    let meta = Resource::new_blocking(
        move || slug.get(),
        |s| async move { fetch_article_meta(&s).await },
    );

    // Non-critical body data — streams normally
    let content = Resource::new(
        move || slug.get(),
        |s| async move { fetch_article_content(&s).await },
    );

    view! {
        <Suspense fallback=|| ()>
            {move || meta.get().map(|m| {
                let m = m.unwrap_or_default();
                view! {
                    <Title text=m.title />
                    <Meta name="og:description" content=m.description />
                }
            })}
        </Suspense>
        <Suspense fallback=|| view! { <ArticleSkeleton /> }>
            {move || content.get().map(|c| view! { <ArticleBody content=c.unwrap_or_default() /> })}
        </Suspense>
    }
}
```

Anti-pattern — `new_blocking` for body content:
```rust
// BAD: blocks the entire HTML stream for non-critical content → slow TTFB
let body = Resource::new_blocking(move || id.get(), |id| async move { fetch_body(id).await });
// CORRECT: use Resource::new — streams the shell immediately, body fills in
```

### Pattern 3 — Transition for Refetchable Data

`<Transition>` keeps old data visible during refetch. Use for tab switches, filter/sort changes, pagination — anywhere the user expects continuity.

```rust
#[component]
pub fn ProductList(category: ReadSignal<String>) -> impl IntoView {
    let products = Resource::new(
        move || category.get(),
        |cat| async move { fetch_products(&cat).await },
    );

    view! {
        // Transition: old products remain visible while new category loads
        <Transition fallback=|| view! { <p>"Loading products..."</p> }>
            {move || products.get().map(|ps| view! {
                <ul>
                    <For each=move || ps.clone().unwrap_or_default() key=|p| p.id let:product>
                        <li>{product.name}</li>
                    </For>
                </ul>
            })}
        </Transition>
    }
}
```

Anti-pattern — `<Suspense>` for filter/tab changes:
```rust
// BAD: Suspense unmounts old content while loading → jarring blank flashes on filter change
view! {
    <Suspense fallback=|| view! { <Spinner /> }>
        // Disappears on every filter change
        {move || products.get().map(|ps| view! { <ProductGrid items=ps.unwrap_or_default() /> })}
    </Suspense>
}
// CORRECT: use <Transition> to keep old data visible during refetch
```

### Pattern 4 — LocalResource for Browser-Only Sources

`LocalResource::new` takes a single fn (source + fetcher combined). It is client-only — never runs on the server. Reserve for browser-only sources: geolocation, IndexedDB, Web Bluetooth, etc.

```rust
// #[island] — LocalResource fetches client-side only. In a #[component] (server-only
// under islands mode) the fetch would never run. See [[leptos-islands]].
#[island]
pub fn GeolocationWidget() -> impl IntoView {
    // @browser-only: Geolocation API does not exist server-side
    let position = LocalResource::new(|| async move {  // @browser-only
        get_browser_geolocation().await
    });

    view! {
        <Suspense fallback=|| view! { <p>"Locating..."</p> }>
            {move || position.get().map(|pos| view! {
                <p>"Lat: " {pos.lat} ", Lon: " {pos.lon}</p>
            })}
        </Suspense>
    }
}
```

Anti-pattern — `LocalResource` for primary page data:
```rust
// BAD: LocalResource skips SSR entirely → blank page on first load, no SEO
let users = LocalResource::new(|| async move { fetch_users().await });
// CORRECT: Resource::new — SSR-streamed, visible in HTML source
```

### Pattern 5 — SSR Mode Selection

Configure the SSR streaming mode on the `LeptosOptions` passed to `leptos_axum`. Choose based on SEO vs TTFB trade-off.

```rust
// In main.rs / server entry — set SSR mode
let conf = get_configuration(None).unwrap();
let mut leptos_opts = conf.leptos_options;
// OutOfOrder = default: streams chunks as they resolve (best TTFB)
// Async: waits for ALL resources before sending HTML (best for static SEO crawlers)
leptos_opts.output_name = "my_app".to_string();
// Use blocking Resources for per-page SEO; keep mode=OutOfOrder for TTFB
```

Available modes and use cases:
- `OutOfOrder` — default; best time-to-first-byte; chunks arrive out of order and are reordered client-side.
- `InOrder` — sequential; predictable but slower than OutOfOrder.
- `Async` — waits for all resources; use ONLY for static site generation or crawlers that cannot execute JS.
- `PartiallyBlocked` — blocking resources block the stream; others stream normally; best balance for SEO-critical pages.

## Anti-Patterns to Block

- `LocalResource` for primary page data (user list, article content, etc.) → use `Resource::new`; SSR-streamed.
- `Resource` read inside `Effect::new` → read inside `<Suspense>` or as a reactive closure in `view!`.
- `Resource::new_blocking` for non-SEO body content → blocks TTFB; use `Resource::new`.
- Missing `<Suspense>` or `<Transition>` wrapper around `Resource.get()` → `get()` returns `None` on server; without wrapper, you get empty content on first load.
- `create_resource` (0.6 API) → replace with `Resource::new(source_fn, fetcher_fn)`.
- `LocalResource` without `// @browser-only` marker → quality-gates step 7 will flag it.
- Calling an async fn directly in `move ||` inside `view!` without a Resource → Leptos cannot track or cache it; double-calls on every reactive update.

## Verification Hooks

```bash
# Detect LocalResource without @browser-only marker
grep -rn 'LocalResource::new\|create_local_resource' src/ | grep -v '@browser-only'

# Detect Resource read inside Effect (double-fetch risk)
grep -rn -A30 'Effect::new' src/ | grep -E 'Resource|\.get\(\)'

# Detect old create_resource API (0.6 → needs migration)
grep -rn 'create_resource\|create_blocking_resource\|create_local_resource' src/

# Detect missing Suspense/Transition wrapper (heuristic: .get() without surrounding Suspense)
grep -rn '\.get()' src/ | grep -v '#\[server\]\|Suspense\|Transition\|//\|test'

# Build SSR to confirm resources compile correctly
cargo check --no-default-features --features=ssr
```

## References

- https://book.leptos.dev/async/10_resources.html (§6.1 Resources)
- https://book.leptos.dev/async/11_suspense.html (§6.2 Suspense)
- https://book.leptos.dev/async/12_transition.html (§6.3 Transition)
- https://book.leptos.dev/ssr/24_hydration_bugs.html (§14.3 SSR modes, §14.4 bugs)
- https://docs.rs/leptos/latest/leptos/struct.Resource.html
- https://docs.rs/leptos/latest/leptos/struct.LocalResource.html
