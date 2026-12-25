---
name: simplify-after-change
description: After a change lands in a stage of work, find and remove code elsewhere in the repo that the change made unnecessary — earlier workarounds, guards, special cases, duplicate tokens or helpers that assumed the old state. Use at the end of every stage, before /code-review, or when asked "what can we drop now?" / "does this make anything redundant?".
context: fork
---

A change often makes something true that wasn't before: a resource is always loaded, a value always present, a rule handled in one place. Code written for the old state then lingers. It lives outside the diff, so a diff review never sees it. This skill finds it.

It is not about removing features. Keep every behavior a real case still needs; remove only what the new state already covers.

## Steps

### 1. List what is now true

From the stage's diff, write down each new guarantee in one line, e.g.:

- "every list's hanzi are loaded when the app starts"
- "the UI font draws hanzi in the serif face"
- "the test environment provides document.fonts"

A change with no new guarantee (a pure bug fix, a new isolated screen) may have nothing to find; say so and stop.

### 2. Find what relied on the old state

For each guarantee, search the whole repo, not just the diff, for code that existed because the guarantee was missing:

- earlier or narrower versions of the same work (a per-screen loader the global one now covers)
- guards and fallbacks for the missing thing (`if (!('x' in y))`, try/catch around it)
- special cases, tokens or styles that encode the old split (a separate font, a variant flag)
- helpers that restate a rule now defined in one place
- tests that only exist to check two copies agree
- open PRs touching the same area (`gh pr list`, then their diffs)

Grep for the names, APIs and concepts involved; read each hit.

### 3. Verify each candidate

For each one, name the case it handled and show the new guarantee covers that case. If a real case is left that the guarantee does not cover, keep the code and note the case. Example: a card waits for its own font even though fonts preload at start, because the app can open straight onto a saved session before the preload finishes.

### 4. Remove

- Make the removal in the same PR as the change that made it redundant, as its own commit or folded into that change.
- If the redundant code belongs to another open PR, make the removal in whichever PR depends on the other, and say so in its description.
- Update docs and specs that describe the removed thing.
- Code must still compile and tests pass after each commit.

### 5. Report

List what was removed and the guarantee that made it redundant, then what was kept and the case that keeps it. Keep it short; a table of guarantee → removed code works well.
