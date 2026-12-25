# Open pull requests, sorted (25 Dec 2026, 11:00 UTC)

Open before: 30. Closed now: 5 (699, 693, 689, 673 already in; 598 replaced). Open after: 25.
Checked with git: ancestry, `git cherry`, and whether each PR's diff is already present in the target branches.
No PR to main is already in PR 704, the shapes branch or `claude/actor-picks` by content.

| PR | What it does | Outcome | Waits for |
|---|---|---|---|
| 704 | Run models on the author's struct (merge 1) | Merge 1 | Room-first checker fix and outside-client test fix on hvng2x; green full CI; recheck |
| 710 | Write an owned call into its holder's step once | Lands alone | 704 on main, main merged in, review, CI |
| 688 | Close wrong passes the engine-model reading found | Lands alone | 704; main merged in (25 behind, conflicts); review; CI |
| 682 | Check an assumption-only model by running the author's getters | Lands alone | 704; main merged in; its review pass holds; CI |
| 679 | Gate: refuse extensions that replace a standard word; MemberImportVisibility | Lands alone | 704; main merged in; soundness review; CI |
| 687 | Tidy upstream ports | Lands alone | main merged in (applies cleanly on hvng2x); CI incl. TLC compare |
| 674 | Output case values without labels | Lands alone | 704; main merged in (conflicts); CI |
| 669 | Nano port: opened account gets the send's value | Lands alone | main merged in (applies cleanly); CI; small, can go before 704 |
| 667 | Say what to write when the gate refuses a statement | Lands alone | 704; main merged in (conflicts); CI |
| 665 | Plain enum in state can skip CaseIterable | Lands alone | 704; main merged in (conflicts); CI |
| 662 | New upstream-comparison mappings | Lands alone | 704; main merged in; TLC run; soundness review |
| 657 | Typed throws in TLA+ expression builders, delete two test-only functions | Lands alone | main merged in (applies cleanly); CI; can go before 704 |
| 655 | Name the action a failed liveness check never takes, suggest @Fair | Lands alone | main merged in (applies cleanly); CI; can go before 704 |
| 694 | Hold the shapes to digests of TLC's graphs (deletes 3,448 fixture lines) | Merge 2 | Shapes branch on main first, then rebase onto it |
| 701 | Accept a copy's absence only from the send's own block (base hvng2x) | Merge 2 | Review; take into the shapes branch |
| 690 | Generic models (base hvng2x) | Lands alone, later | 704 on main, then retarget to main; review |
| 672 | Composed Checker (merge 3) | Merge 3 | Merge 2; refinement (696), speed, random runs |
| 686 | Spill the composed Checker's states to disk (base 672) | Merge 3 | Review; take into 672 |
| 696 | Composed Checker: refinement claims (base 672) | Merge 3 | Review; take into 672 |
| 711 | Follows 696 (base 696's branch) | Merge 3 | 696 |
| 625 | Gate reads copies that hold members (101 of 195) | Decide: likely replaced by the shapes branch's copies work | Owner of copies confirms nothing in it is missing from the shapes branch |
| 668 | Move CallRouting/CallSlot to test fixtures (plus old shape commits and a WIP) | Decide: stale, 36 behind, mixed contents | Owner splits out the CallRouting move or closes |
| 607 | Checker runs refinement, view searches, public-action checks | Decide: likely replaced by the composed Checker (696) | Confirm the composed Checker covers it |
| 620 | Random-runs prototype with planted deli bugs | Decide: prototype, never to merge as is | Close as a prototype, branch kept |
| 586 | Reduce linked members with their own steps | Decide: prototype, never merge; the linked reduction is deleted in merge 2 | Close as replaced, branch kept |

Merge 2 will be one PR from `claude/project-thread-o53tkt-shapes` to main, opened after 704 lands, with app entry points
(`claude/actor-picks`) and #oneOf (`claude/project-thread-o53tkt-oneof-wip`) landing as their own PRs beside it.
