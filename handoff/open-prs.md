# Open pull requests, sorted (25 Dec 2026, 11:00 UTC; queue 12:10 UTC)

## THE QUEUE (one line, in this order; owner: the merge-queue work)
1. **PR 704** (branch `claude/project-thread-hvng2x`): auto-merge armed; lands when CI is green.
2. **One batch of small reviewed fixes**: PR 710, PR 712, the identity fix (`claude/project-thread-hbx1gz-identity-ext`)
   and the `_mostSends` fix: whatever has passed review when 704 lands, on one branch, one CI run.
3. **The second merge**: ONE branch, `claude/project-thread-o53tkt-merge2`, = the shapes branch + the app entry points
   (`claude/actor-picks`, after its owner merges 704's head into it) + owned copies if ready. Once it exists, nobody
   pushes to the old shapes or actor-picks branches; later work starts from it and comes back to it within a day.
   After every landing on main, merge main into it at once.
4. **Delete the old runtime** (about 8,450 hand-written and 6,900 generated lines).


Open before: 30. Open now: 16. Closed: 699, 693, 689, 673 (already in); 598 (replaced by the #oneOf line); 586, 607, 620, 668
(replaced, prototype or stale; no test or fixture file in 607 or 668 is missing elsewhere); 655, 657, 669, 674, 665, 687
(combined unchanged into PR 712, one CI run after 704). All branches kept.
Checked with git: ancestry, `git cherry`, and whether each PR's diff is already present in the target branches.
No PR to main is already in PR 704, the shapes branch or `claude/actor-picks` by content.

| PR | What it does | Outcome | Waits for |
|---|---|---|---|
| 704 | Run models on the author's struct (merge 1) | Merge 1 | Room-first checker fix and outside-client test fix on hvng2x; green full CI; recheck |
| 710 | Write an owned call into its holder's step once | Lands alone | 704 on main, main merged in, review, CI |
| 688 | Close wrong passes the engine-model reading found | Lands alone | 704; main merged in (25 behind, conflicts); review; CI |
| 682 | Check an assumption-only model by running the author's getters | Lands alone | 704; main merged in; its review pass holds; CI |
| 679 | Gate: refuse extensions that replace a standard word; MemberImportVisibility | Lands alone | 704; main merged in; soundness review; CI |
| 712 | Five small PRs combined (655, 657, 669, 674, 687); 665 dropped at 286a6d76b (its PlainEnumTests and UnlabeledOutputTests sit in ungated Tests/TestingTests, so #check has no gate record; move them to a gated target, then re-add) | Lands alone | 704 on main, then main merged in and one full CI run |
| 667 | Say what to write when the gate refuses a statement | Lands alone | 704; conflicted with 665 in StmtReader.swift; 665 is out of 712 now, so 667 may join the batch |
| 662 | New upstream-comparison mappings | Lands alone | 704; main merged in; TLC run; soundness review |
| 694 | Hold the shapes to digests of TLC's graphs (deletes 3,448 fixture lines) | Merge 2 | Shapes branch on main first, then rebase onto it |
| 701 | Accept a copy's absence only from the send's own block (base hvng2x) | Merge 2 | Review; take into the shapes branch |
| 690 | Generic models (base hvng2x) | Lands alone, later | 704 on main, then retarget to main; review |
| 672 | Composed Checker (merge 3) | Merge 3 | Merge 2; refinement (696), speed, random runs |
| 686 | Spill the composed Checker's states to disk (base 672) | Merge 3 | Review; take into 672 |
| 696 | Composed Checker: refinement claims (base 672) | Merge 3 | Review; take into 672 |
| 711 | Follows 696 (base 696's branch) | Merge 3 | 696 |
| 625 | Gate reads copies that hold members (101 of 195) | Merge 2 | Close when the shapes branch's PR opens and nothing in it is found missing |

Merge 2 will be one PR from `claude/project-thread-o53tkt-shapes` to main, opened after 704 lands, with app entry points
(`claude/actor-picks`) and #oneOf (`claude/project-thread-o53tkt-oneof-wip`) landing as their own PRs beside it.

## Later, small

- Plain-Swift value printing. Commits `ecb154b` and `4abb82b` (only its `TLAValue.swift` and `TLAValueRenderingTests.swift` parts) are on the pushed branch `claude/split-on-shared`. `TLAValue.description` spells TLA+ text in plain Swift, so apps print values without the TLA+ syntax library. The syntax-tree form moves to `Formal/TLAValue+Syntax.swift`. Output was identical to the old printing on 32,104 generated values, reserved field names included, and a test keeps the two equal. It needs a rebase after 704. No PR yet. (Thread "Split the checker from the runtime".)
