---
name: rust-collections
description: >
  Canonical reference for Vec<T>, String/&str, and HashMap<K,V> usage in Rust.
  Covers: Vec push/get-vs-index, capacity/with_capacity, iteration, iterator-invalidation
  borrow-checker trap (holding &T into Vec while pushing), String UTF-8 internals,
  why integer indexing a String panics at compile time, byte/char/grapheme distinction,
  push_str vs + vs format! hot-loop cost, &str params over &String, HashMap entry API
  (entry().or_insert() / or_insert_with()), ownership of inserted values, get() returning
  Option vs direct [&k] panic, contains_key+insert anti-pattern, .clone() whole-collection
  anti-pattern. Auto-triggers on ANY Vec/String/HashMap construction or indexing, any
  `[i]` index access, any String/&str conversion or concatenation, any `.insert()` in a
  loop, any fn accepting `&Vec<T>` or `&String` as a parameter.
---

# Common Collections

Rust's standard library provides three heap-allocated collections that cover the vast
majority of use cases: **`Vec<T>`** (growable list), **`String`** (owned UTF-8 text),
and **`HashMap<K,V>`** (key–value store). Because they live on the heap, their sizes do
not need to be known at compile time and they can grow or shrink at runtime.

The Rust Book dedicates Chapter 8 to these three types. The rules here are grounded in
that chapter; every Book citation below links to the relevant section.

---

## When to Use

Invoke this skill whenever the code under review or generation involves:

- Any `Vec<T>` construction, indexing (`[i]`), `.get()`, `.push()`, `.extend()`, or iteration.
- Any `String` / `&str` conversion, concatenation (`+`, `push_str`, `format!`), or byte/char slicing.
- Any `HashMap<K,V>` (or `BTreeMap`) construction, `.insert()`, `.get()`, `.contains_key()`, or `.entry()`.
- Any function parameter typed `&Vec<T>` or `&String` (always wrong — see Forbidden 2).
- Any `.clone()` call on a collection-typed receiver.
- Any `[i]` subscript on a variable whose bounds are not statically proven.

---

## Core Idioms

```rust
// ✅ Use .get(i) — returns Option<&T>, never panics
if let Some(elem) = v.get(i) { /* safe */ }

// ❌ v[i] panics if i >= v.len(); only use when the index is proven in-bounds
let elem = v[i];   // panic risk
```

```rust
// ✅ Accept &str, not &String — works with string literals AND owned Strings
fn greet(name: &str) { ... }

// ❌ Unnecessarily restricts callers to String; they must allocate just to call you
fn greet(name: &String) { ... }
```

```rust
// ✅ entry API — single lookup, single branch
*word_counts.entry(word).or_insert(0) += 1;

// ❌ Double lookup; also has a TOCTOU window in concurrent code
if !word_counts.contains_key(word) {
    word_counts.insert(word, 0);
}
```

```rust
// ✅ Pre-allocate when the final size is known
let mut v: Vec<u8> = Vec::with_capacity(items.len());
for item in &items { v.push(encode(item)); }

// ❌ Repeated reallocations when the size is predictable
let mut v: Vec<u8> = Vec::new();
for item in &items { v.push(encode(item)); }
```

```rust
// ✅ Iterate by reference — no ownership transfer, no copy cost
for item in &v { process(item); }

// ❌ Iterating by value moves each element out; Vec<T> must be Copy or you lose it
for item in v { process(item); }   // v is consumed
```

---

## Forbidden Patterns

### Forbidden 1 — Unchecked `vec[i]` / `map[&k]` Index

**Forbidden:** `let x = v[i];` or `let x = map[&key];` without prior bounds/key check.

**Why (Book §8.1):** "When the `get` method is passed an index that is outside the
vector, it returns `None` without panicking. … You would use this method if accessing an
element beyond the range of the vector may happen occasionally under normal circumstances."
Direct `[]` indexing panics immediately; `HashMap::index` panics with "key not found".

```rust
// ❌ Panics when i >= v.len() or when key is absent
let third = v[2];
let score = scores[&team];

// ✅ Return Option; handle the absent case explicitly
let third = v.get(2);
let score = scores.get(&team).copied();
```

```bash
# Detector (heuristic — flags direct subscript access on any named variable)
# heuristic — matches all identifier[…] expressions including array/slice literals and
# loop indices; rustc/clippy is the real gate. Triage: ignore &[u8], b"…", and test
# fixtures. Ignore any match already annotated // @proven-bounds.
grep -rn -E '[a-z_][a-z_0-9]*\[' src/ | grep -v '// @proven-bounds\|&\[u8\]\|b"'
```

---

### Forbidden 2 — `&Vec<T>` or `&String` as Function Parameter

**Forbidden:** `fn foo(v: &Vec<T>)` or `fn foo(s: &String)`.

**Why (Book §8.1 + §8.2):** Passing `&Vec<T>` forces callers to hold an owned `Vec`;
passing `&[T]` accepts both `Vec<T>` and array/slice references. Similarly, `&String`
forces an owned `String`; `&str` accepts string literals, `String::as_str()`, and any
string slice. Using the wider reference type costs nothing at runtime and broadens the
API surface for free.

```rust
// ❌ Callers must own a Vec<T> / String to call these
fn sum(values: &Vec<i32>) -> i32 { ... }
fn shout(msg: &String) -> String { ... }

// ✅ Accept the widest reference that suffices
fn sum(values: &[i32]) -> i32 { ... }
fn shout(msg: &str) -> String { ... }
```

```bash
# Detector
grep -rn '&Vec<' src/ | grep -v '//'
grep -rn '&String' src/ | grep 'fn ' | grep -v '//'
```

---

### Forbidden 3 — Byte-Indexing or Byte-Slicing a `String` at Arbitrary Offsets

**Forbidden:** `&my_string[n..m]` where `n` or `m` are not verified char boundaries; any
arithmetic on byte offsets derived from `String::len()`.

**Why (Book §8.2):** "If you try to access a portion of a String using slicing with byte
indices that are not on character boundaries, your program will panic … because of an
attempt to slice in the middle of a multi-byte character." Rust strings are UTF-8; a
single Unicode scalar value can occupy 1–4 bytes. Slicing at an interior byte of a
multi-byte character produces a panic at runtime, not at compile time.

```rust
// ❌ "Зд" — 'З' occupies bytes 0..2; [0..1] slices inside it → runtime panic
let s = "Зд";
let first = &s[0..1];   // thread 'main' panicked: byte index 1 is not a char boundary

// ✅ Iterate by char() to work with characters safely
let first_char = "Зд".chars().next();

// ✅ When you need a substring by character position, collect then index
let first_two: String = "Зд".chars().take(2).collect();
```

```bash
# Detector (heuristic — bracket-range slice on any indexed expression)
# heuristic — false-positive rate is very high; this matches all range-index expressions
# including safe Vec/array/slice operations. Only investigate matches where the indexed
# expression is a String or &str variable. Ignore matches on &[u8], [u8; N], Vec<u8>,
# or any non-String type. rustc/clippy is the real gate.
grep -rn -E '\[.*\.\..*\]' src/ | grep -v '// @byte-safe\|&\[u8\]\|b"'
```

---

### Forbidden 4 — `contains_key` + `insert` Instead of `entry` API

**Forbidden:** `if !map.contains_key(k) { map.insert(k, v); }` or the equivalent
`if map.get(k).is_none()` pattern.

**Why (Book §8.3):** The `entry` API was designed precisely to solve this: "The return
value of the `entry` method is an enum called `Entry` that represents a value that might
or might not exist. … The `or_insert` method on `Entry` is defined to return a mutable
reference to the value for the corresponding `Entry` key if that key exists, and if not,
inserts the parameter as the new value for this key and returns a mutable reference to
the new value." Two separate lookups are slower, and the double-access pattern is a
maintenance trap — the two lines can get separated by future edits.

```rust
// ❌ Two map lookups; intent is split across two lines
if !counts.contains_key(&word) {
    counts.insert(word.clone(), 0);
}
if let Some(count) = counts.get_mut(&word) { *count += 1; }

// ✅ One lookup; returns a &mut V you can update immediately
let count = counts.entry(word).or_insert(0);
*count += 1;
```

```bash
# Detector
grep -rn 'contains_key' src/ -A2 | grep 'insert' | grep -v '// @intentional'
```

---

### Forbidden 5 — Cloning a Whole Collection to Read It

**Forbidden:** `let copy = my_vec.clone(); for x in copy { ... }` or
`let snapshot = map.clone(); let v = snapshot.get(&k);` purely to satisfy the borrow
checker.

**Why:** Cloning an entire collection to read it is an O(n) allocation that is almost
always unnecessary. The borrow checker only requires that you do not hold a `&T`
reference into the collection while performing a mutable operation on it. Iterating by
reference (`&v` / `&map`) or restructuring the code to separate the read and write phases
eliminates the clone.

```rust
// ❌ Clones every element just to iterate
let copy = names.clone();
for name in copy {
    println!("{name}");
}

// ✅ Iterate by reference — zero allocations
for name in &names {
    println!("{name}");
}
```

```bash
# Detector (heuristic — .clone() called on an identifier)
# heuristic — matches all .clone() calls including legitimate scalar clones (u32, Uuid,
# String for a single value, etc.). Focus only on receivers whose type is a collection
# (Vec, HashMap, HashSet, BTreeMap, VecDeque, String used as a buffer). Scalar .clone()
# calls are expected and should not be flagged. rustc/clippy is the real gate.
grep -rn '\.clone()' src/ | grep -v '// @intentional-clone\|Arc::clone\|Rc::clone'
```

---

### Forbidden 6 — Building a `String` with Repeated `+` in a Hot Loop

**Forbidden:** `result = result + &fragment;` or `result += &fragment;` inside a loop
over many items.

**Why (Book §8.2):** The `+` operator calls `add(self, s: &str)`, which moves ownership
of the left-hand `String`. If the LHS lacks sufficient spare capacity an allocation and
copy occurs, making per-iteration allocation likely in a hot loop because the intermediate
capacity is unknown. `push_str` is always in-place; `with_capacity` guarantees at most
one allocation for the whole loop. `write!` on a `String` (which implements `fmt::Write`)
avoids the macro overhead of `format!` in tight loops.

```rust
// ❌ N allocations for N fragments
let mut result = String::new();
for part in &parts {
    result = result + part;    // moves result, allocates new String each time
}

// ✅ push_str mutates in-place; single allocation amortised across appends
let mut result = String::with_capacity(parts.iter().map(|s| s.len()).sum());
for part in &parts {
    result.push_str(part);
}

// ✅ format! is fine for a small, fixed number of pieces
let label = format!("{}-{}-{}", prefix, id, suffix);
```

```bash
# Detector (heuristic — += or = … + inside a for/while/loop block)
grep -rn 'result = result +\|result +=' src/ | grep -v '//'
```

---

### Forbidden 7 — Holding a `&T` into a `Vec` While Mutating It

**Forbidden:** Taking an immutable reference into a `Vec` and then calling any method
that can reallocate (`push`, `append`, `extend`, `insert`, `reserve`, `resize`, …) while
that reference is still live.

**Why (Book §8.1):** "The reason for the error is due to the way vectors work: because
vectors put the values next to each other in memory, adding a new element onto the end of
the vector might require allocating new memory and copying the old elements to the new
space if there isn't enough room. … The reference to the first element would be pointing
to deallocated memory." The borrow checker makes this a compile error, but the intent
behind the rule is that the reference genuinely would dangle if reallocation occurred.

```rust
// ❌ Compile error: immutable borrow of v[0] is live across v.push(6)
let mut v = vec![1, 2, 3, 4, 5];
let first = &v[0];
v.push(6);                          // error[E0502]
println!("first = {first}");

// ✅ Copy the value before mutating (index is @proven-bounds: vec has 5 elements, index 0)
let mut v = vec![1, 2, 3, 4, 5];
let first_val = v.get(0).copied().unwrap_or_default(); // @proven-bounds
v.push(6);
println!("first = {first_val}");

// ✅ Or finish all reads before all writes
let mut v = vec![1, 2, 3, 4, 5];
println!("first = {}", v.get(0).copied().unwrap_or_default()); // @proven-bounds
v.push(6);
```

```bash
# Detector — this is a compile error, not a runtime bug; cargo clippy / rustc catches it.
# Heuristic to spot the pattern in review:
grep -rn '\.push\|\.append\|\.extend' src/ -B5 | grep '= &'
```

---

## Quick Reference

| # | Forbidden Pattern | Correct Alternative |
|---|---|---|
| 1 | `v[i]` / `map[&k]` without bounds check | `.get(i)` / `.get(&k)` returning `Option` |
| 2 | `fn foo(v: &Vec<T>)` / `fn foo(s: &String)` | `fn foo(v: &[T])` / `fn foo(s: &str)` |
| 3 | `&s[n..m]` at unverified byte offsets | `.chars().take(n)` or verified char boundaries |
| 4 | `contains_key` + `insert` double lookup | `.entry(k).or_insert(v)` |
| 5 | `.clone()` whole collection just to read | iterate by reference `&v` / `&map` |
| 6 | `result = result + &frag` in a hot loop | `result.push_str(&frag)` with `with_capacity` |
| 7 | Holding `&v[i]` live across `.push()` | Copy the value out, or read before writing |

---

## Verification Hooks

Run all detectors as a single sweep after generating or reviewing collection code:

```bash
# 1. Unchecked subscript (any identifier[…])
grep -rn -E '[a-z_][a-z_0-9]*\[' src/ | grep -v '// @proven-bounds\|&\[u8\]\|b"'

# 2. &Vec<T> / &String parameters
grep -rn '&Vec<' src/ | grep -v '//'
grep -rn '&String' src/ | grep 'fn ' | grep -v '//'

# 3. Byte-range slice (high false-positive rate — triage for String/&str receivers only)
grep -rn -E '\[.*\.\..*\]' src/ | grep -v '// @byte-safe\|&\[u8\]\|b"'

# 4. contains_key + insert double lookup
grep -rn 'contains_key' src/ -A2 | grep 'insert' | grep -v '// @intentional'

# 5. Whole-collection clone (focus on Vec/HashMap/HashSet receivers)
grep -rn '\.clone()' src/ | grep -v '// @intentional-clone\|Arc::clone\|Rc::clone'

# 6. + operator in a loop
grep -rn 'result = result +\|result +=' src/ | grep -v '//'

# 7. Mutation adjacent to a reference (compile error — rustc catches; heuristic for review)
grep -rn '\.push\|\.append\|\.extend' src/ -B5 | grep '= &'
```

---

## Book References

| Topic | Book section | URL |
|---|---|---|
| Common collections overview | Chapter 8 intro | https://doc.rust-lang.org/book/ch08-00-common-collections.html |
| Vec: creation, get vs `[]`, iteration, borrow rule | §8.1 Storing Lists of Values with Vectors | https://doc.rust-lang.org/book/ch08-01-vectors.html |
| String: UTF-8, indexing panic, push_str, slicing | §8.2 Storing UTF-8 Encoded Text with Strings | https://doc.rust-lang.org/book/ch08-02-strings.html |
| HashMap: entry API, ownership, get, iteration | §8.3 Storing Keys with Associated Values in Hash Maps | https://doc.rust-lang.org/book/ch08-03-hash-maps.html |

---

## Related Skills

- **rust-iterators-closures** — consuming and adapting Vec/HashMap via iterator chains
  (`map`, `filter`, `collect`, `fold`); lazy vs eager evaluation; `collect::<Vec<_>>()`.
- **rust-ownership-borrowing** — the ownership model that underlies Forbidden 5 and 7:
  move semantics, borrow rules, and lifetime elision.
