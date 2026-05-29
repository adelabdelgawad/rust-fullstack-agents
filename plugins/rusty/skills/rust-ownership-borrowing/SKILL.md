---
name: rust-ownership-borrowing
description: Canonical reference for Rust ownership, borrowing, and slice rules with grep detectors for common borrow-checker bugs. Covers: move semantics and ownership transfer, Copy vs move types, the borrowing rules (any number of shared `&` references XOR exactly one `&mut`; references must always be valid), Non-Lexical Lifetimes (NLL) and reference scope, slices and how they prevent index-invalidation bugs, and when to borrow vs clone vs move. Trigger keywords: move, borrow, &mut, ownership, clone, E0382, E0499, E0502, E0505, E0507, E0515, dangling, lifetime of borrow, slice, use of moved value, cannot borrow as mutable, cannot borrow as immutable, cannot move out of. Auto-triggers when: the compiler emits E0382 (use of moved value), E0499 (cannot borrow as mutable more than once), E0502 (cannot borrow as mutable because it is also borrowed as immutable), E0505 (cannot move out of because it is borrowed), E0507 (cannot move out of value behind a & reference), E0515 (cannot return reference to local data); on any `.clone()` call introduced solely to silence a borrow-checker error; on `&mut` aliasing or simultaneous `&` + `&mut` to the same binding; on any function that takes `&Vec<T>` or `&String` instead of `&[T]` or `&str`.
---

# Ownership & Borrowing

Rust's ownership system is the compile-time mechanism that eliminates memory safety bugs — dangling pointers, double frees, data races — without a garbage collector. Three invariants underpin everything: each value has exactly one owner, ownership can be transferred (moved) but not shared without borrowing, and when the owner goes out of scope the value is dropped. Borrowing overlays the ownership model with a rule that enforces aliasing XOR mutation: at any point you may hold any number of shared `&` references *or* exactly one `&mut`, never both simultaneously. Non-Lexical Lifetimes (NLL) shorten a reference's scope to its last use rather than the enclosing block, eliminating many false positives while preserving all safety guarantees. Slices are fat pointers that couple an index and a length to their source data, so the compiler can statically reject index-invalidation patterns that separate index+integer pairs cannot catch.

## When to Use

- When diagnosing or fixing any borrow-checker error (E0382, E0499, E0502, E0505, E0507, E0515).
- Before adding `.clone()` — understand *why* the borrow fails first; clone may be the wrong fix.
- When reviewing a function signature that takes `&Vec<T>`, `&String`, or `Box<T>` where a slice or reference would suffice.
- When a function returns a reference and you are unsure whether the lifetime is sound.
- Do NOT use for lifetime annotation questions beyond basic borrows — see `rust-lifetimes`.
- Do NOT use for `Arc`/`Rc`/`Mutex` shared-ownership patterns — see `rust-smart-pointers`.

---

## Core Idioms

### Borrow instead of move when the caller still needs the value

```rust
// ❌ moves s into the function — caller cannot use s afterward (E0382)
fn print_len(s: String) { println!("{}", s.len()); }

let s = String::from("hello");
print_len(s);
println!("{s}"); // error[E0382]: use of moved value: `s`
```

```rust
// ✅ borrow: caller retains ownership; function borrows for the duration of the call
fn print_len(s: &str) { println!("{}", s.len()); }

let s = String::from("hello");
print_len(&s);
println!("{s}"); // fine — s was never moved
```

### NLL: a shared borrow ends at its last use, not the enclosing block

```rust
// ✅ r1 and r2 are last used before r3 is created — no overlap, compiles under NLL
let mut s = String::from("hello");
let r1 = &s;
let r2 = &s;
println!("{r1} and {r2}"); // r1, r2 scopes END here
let r3 = &mut s;           // safe — no active & reference remains
r3.push_str(" world");
```

### Clone deliberately, not reflexively

```rust
// ❌ clones only to silence E0382, not because two independent copies are needed
fn process(items: Vec<Item>) { /* consumes items */ }
process(my_items.clone());
```

```rust
// ✅ borrow when you don't need ownership; clone only when two owners are truly required
fn process(items: &[Item]) { /* borrows items */ }
process(&my_items); // no allocation — caller still owns my_items
```

---

## Forbidden Patterns

### Forbidden 1 — Clone-to-Silence-Borrow-Checker

```rust
// ❌ reflexive clone added only to stop E0382
let name = String::from("Alice");
do_something(name.clone());
println!("{name}");
```

```rust
// ✅ pass a borrow — zero allocation, intent is clear
fn do_something(s: &str) { /* ... */ }
let name = String::from("Alice");
do_something(&name);
println!("{name}");
```

*Why: the Book calls `.clone()` a signal "that some arbitrary code is being executed and that code may be expensive" — use it only when two genuinely independent copies are required ("What Is Ownership?" — "Variables and Data Interacting with Clone").*

```bash
# Detector
grep -rn '\.clone()' src/
# False positives: intentional clones for genuinely independent copies are expected;
# flag only those adjacent to an E0382 fix or where a &T param would suffice.
```

---

### Forbidden 2 — Holding `&` and `&mut` to the Same Binding Simultaneously

```rust
// ❌ mix of &s (immutable) and &mut s (mutable) — E0502
let mut s = String::from("hello");
let r = &s;
s.push_str(" world"); // error[E0502]: cannot borrow `s` as mutable
                      //   because it is also borrowed as immutable
println!("{r}");
```

```rust
// ✅ let the immutable borrow end (NLL) before taking the mutable borrow
let mut s = String::from("hello");
let r = &s;
println!("{r}"); // r's scope ends here
s.push_str(" world"); // safe — no active &s in scope
```

*Why: shared references guarantee the data does not change while they exist; allowing a `&mut` alongside them would invalidate that guarantee and enable data races ("References and Borrowing" — "Mutable References").*

```bash
# Detector — mutations on a binding that may have a live & borrow above it
grep -rn -E '\.push\b|\.push_str|\.insert\b|\.clear\b|\.retain\b' src/
# False positives: fires on every mutation call in the codebase; most are safe.
# Manual check: does the same binding appear as &binding earlier in the same block?
```

---

### Forbidden 3 — Returning a Reference to a Local Variable

```rust
// ❌ reference to local goes out of scope on return (E0515)
fn make_upper(s: &str) -> &str {
    let owned = s.to_uppercase();
    &owned // error[E0515]: cannot return reference to local variable `owned`
}
```

```rust
// ✅ return owned data; the caller decides whether to borrow it
fn make_upper(s: &str) -> String {
    s.to_uppercase()
}

// ✅ or: return a borrow of the *input*, not of a local
fn first_word(s: &str) -> &str {
    s.split_whitespace().next().unwrap_or("")
}
```

*Why: Rust guarantees "references must always be valid" — the compiler ensures data does not go out of scope before a reference to it does ("References and Borrowing" — "Dangling References").*

```bash
# Detector — functions with &str/&T return type; inspect for local allocations inside
grep -rn 'fn .*-> &' src/ | grep -v '//'
# Follow up: check whether the reference derives from a local or from a parameter.
```

---

### Forbidden 4 — Moving Out of a Borrowed Value

```rust
// ❌ extracting ownership from behind a & reference (E0507)
struct Config { name: String }
fn extract_name(c: &Config) -> String {
    c.name // error[E0507]: cannot move out of `c.name` which is behind a `&` reference
}
```

```rust
// ✅ return a borrow of the field, or clone if an owned copy is genuinely needed
fn borrow_name(c: &Config) -> &str { &c.name }
fn owned_name(c: &Config) -> String { c.name.clone() }
```

*Why: borrowing does not confer ownership; moving a field out of a `&T` would leave the owner's memory in an undefined state ("What Is Ownership?" — "Variables and Data Interacting with Move").*

```bash
# Detector — functions returning owned types whose only source is a & parameter
grep -rn 'fn .*-> String\b' src/ | grep -v '\.clone()\|to_string()\|format!\|to_owned()'
# High false-positive rate on multi-line fns: the grep -v filter only suppresses
# lines where the fix call appears on the same signature line; in the typical
# multi-line form the body is on separate lines so the filter never fires.
# Treat every hit as requiring manual inspection, not as a confirmed bug.
```

---

### Forbidden 5 — `&Vec<T>` or `&String` Parameters Instead of `&[T]` or `&str`

```rust
// ❌ rigid types force callers to hold a Vec/String even when a slice or literal suffices
fn total(values: &Vec<i32>) -> i32 { values.iter().sum() }
fn greet(name: &String) { println!("Hi {name}"); }
```

```rust
// ✅ slice/str accept Vec, arrays, literals, and sub-slices without allocation
fn total(values: &[i32]) -> i32 { values.iter().sum() }
fn greet(name: &str) { println!("Hi {name}"); }
```

*Why: "Defining a function to take a string slice instead of a reference to a String makes our API more general and useful without losing any functionality" ("The Slice Type" — "String Slices as Parameters").*

```bash
# Detector
grep -rn -E 'fn .*\(&Vec<|: &Vec<|: &String\b' src/ | grep -v '//'
# False positives: inherent methods on types that specifically own Vec/String are fine.
```

---

### Forbidden 6 — Index + Integer Pair Instead of a Slice

```rust
// ❌ index stored separately goes stale when the collection is mutated
fn first_word_index(s: &str) -> usize {
    s.find(' ').unwrap_or(s.len())
}
let mut s = String::from("hello world");
let end = first_word_index(&s); // index detached from s
s.clear();   // s is now empty; `end` is meaningless but the compiler cannot warn
```

```rust
// ✅ slice: the compiler prevents mutation while the slice borrows the source
fn first_word(s: &str) -> &str {
    s.split_whitespace().next().unwrap_or(s)
}
let mut s = String::from("hello world");
let word = first_word(&s);
// s.clear(); // error[E0502]: cannot borrow `s` as mutable — `word` borrows it immutably
println!("{word}");
```

*Why: "Slices make this bug impossible and let us know much sooner that we have a problem with our code" ("The Slice Type" — "String Slices"). Keeping an index and its source collection as separate variables is error-prone: the index goes stale the moment the collection is mutated and the compiler has no way to warn.*

```bash
# Detector — functions returning usize that operate on &str/String (stale-index risk)
grep -rn 'fn .*-> usize' src/ | grep -v '//'
# Review: does the returned index outlive its source, and is the source mutated afterward?
```

---

### Forbidden 7 — Multiple `&mut` to the Same Data in the Same Scope

```rust
// ❌ two simultaneous &mut references to the same Vec (E0499)
let mut data = vec![1, 2, 3];
let a = &mut data;
let b = &mut data; // error[E0499]: cannot borrow `data` as mutable more than once at a time
a.push(4);
b.push(5);
```

```rust
// ✅ mutate directly, or use NLL to ensure non-overlapping scopes
let mut data = vec![1, 2, 3];
data.push(4);
data.push(5);

// ✅ for disjoint sub-slices, split_at_mut is the safe escape hatch
let (left, right) = data.split_at_mut(2);
left[0] = 10;
right[0] = 20;
```

*Why: two simultaneous mutable references create the aliasing that enables data races; Rust "prevents data races at compile time" by refusing this at the type level ("References and Borrowing" — "Mutable References").*

```bash
# Detector — multiple &mut bindings from the same variable in nearby lines
grep -rn '= &mut ' src/ | awk -F: '{print $1}' | sort | uniq -d
# False positives: any file with two &mut bindings to *different* data fires this;
# restrict attention to same-scope bindings that refer to the same variable.
# Then inspect those files for same-scope double &mut to the same binding.
```

---

## Book References

| Section Title | URL |
|---|---|
| Understanding Ownership (chapter intro) | https://doc.rust-lang.org/book/ch04-00-understanding-ownership.html |
| What Is Ownership? | https://doc.rust-lang.org/book/ch04-01-what-is-ownership.html |
| References and Borrowing | https://doc.rust-lang.org/book/ch04-02-references-and-borrowing.html |
| The Slice Type | https://doc.rust-lang.org/book/ch04-03-slices.html |

Load-bearing rules cited verbatim:

- **Three Ownership Rules** ("What Is Ownership?" — "Ownership Rules"): (1) Each value has an owner. (2) There can only be one owner at a time. (3) When the owner goes out of scope, the value will be dropped.
- **Borrowing Rules** ("References and Borrowing" — "The Rules of References"): At any given time, you can have *either* one mutable reference *or* any number of immutable references. References must always be valid.
- **NLL scope** ("References and Borrowing"): "A reference's scope starts from where it is introduced and continues through the last time that reference is used."
- **Dangling reference guarantee** ("References and Borrowing" — "Dangling References"): "The compiler will ensure that the data will not go out of scope before the reference to the data does."

---

## Related Skills

- `rust-lifetimes` — explicit lifetime annotations, elision rules, `'static` vs named lifetimes, variance.
- `rust-smart-pointers` — `Box<T>`, `Rc<T>`, `Arc<T>`, `RefCell<T>`, interior mutability, when shared ownership is appropriate.
- `rust-iterators-closures` — iterator adaptors, closure capture modes (`move` closures), `FnOnce`/`FnMut`/`Fn` bounds and their relationship to ownership.
