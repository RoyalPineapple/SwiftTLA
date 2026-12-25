# Open pull requests, sorted (25 Dec 2026, 11:00 UTC; queue 18:10 UTC)

## THE QUEUE (18:10 UTC 25 Dec; owner: the merge-queue work)
Landed today: **PR 704** (main b933f9aa, merge 1: the struct is the state) and **PR 712** (main e6050b10: 655, 657,
665, 669, 674, 687 and 713 together). 713 closed as included.
1. **PR 715** (CI only: LinkedRunTests from the ordinary job's build): auto-merge armed. Its own `swift-tests` shows a
   draft-time failure; the manual run 51822144525 on the same head (f36e272a5) reports later and supersedes it.
2. **Next small batch**: PR 710 at f9d530332 (reviewer's two-line request-as-pick fix and its Q1 test, ShelfVisit, added;
   HOLD: reviewers disagree on whether early outputs can reorder sends, "Prove our checks are sound" settles it with a
   test). PR 716 (NoStuckMailbox claim): BLOCK at e47adf04 (static most sends vs actual; soundness/review-716). PR 714:
   BLOCK MEDIUM (allow-list by bare name). 667, 679 (recheck of 704e033c6 pending), 682 (needs main merged).
3. **The second merge**: ONE branch `claude/project-thread-o53tkt-merge2` (shapes + app entry points, main merged in
   at 4e99f6697). Nobody pushes to the old shapes or actor-picks branches. Review BLOCK HIGH at baf0974a
   (soundness/review-merge2/BLOCKERS.md): B1 #check's SystemMachine counts the holder's own turns as busy while the app
   counts only `_holdsActions` turns (OwnTick: wrong HELD); B2 quiet-member startup. Its owner fixes both and says when
   the shape suite is clean; then one CI run (no auto-merge), then a recheck of the whole diff.
4. **Delete the old runtime** (about 8,450 hand-written and 6,900 generated lines).
Runner rule: one full run at a time; cancel what competes with the PR at the head of the queue, list it below, and
restart it after.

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
| 662 | New upstream-comparison mapping kinds (function values, set variants, printed tuples), a one-to-one guard on value tables, and a TLC reader fix for records that wrap across lines | Lands alone | Head 8a75c819 has main merged in (98798ab4), and 136 parity tests pass locally. TLC run 51785735239 was cancelled in prepare; dispatch again for paxos-mcvoting, turing-paxos-voting, byzpaxos-voteproof, dijkstra-mutex-1, car-talk-puzzle-1/2, print-values-0 (on 535fc1e3 all but print-values-0 passed). Then the soundness review; it changes what counts as a match |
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

## Runs cancelled to free runners for 704 (25 Dec 13:13 UTC, at the owner's request)
Restart after 704 lands (dispatch ci.yml at each branch's current head):
- claude/project-thread-grtg5k-kinds 8a75c819c: CI 51785736473, Independent Validation Pipeline 51785735239
- claude/shadowing-extensions-1798124175 09f7d1ebd: CI 51788095773
- claude/project-thread-o53tkt-small-batch 286a6d76b: CI 51790401410, Exported TLA+ 51790401430

Ports thread ("Merge and finish the port rewrites"), still to do: the Atom-bag ports (Flash, WriteThroughCache, TuringPaxos, Nano, MultiPaxos atoms; plan in the 687 body); Boulanger -1 needs a value mapping; records still need ordering for paxos/sailfish/kvsnap oracle cases (Hunt bugs thread); README suite sentence held for the owner (upstream-suite/*.md).
- 14:10 UTC: main CI 51797179595 and Exported TLA+ 51797179687 on b933f9aa (704's landing) cancelled so PR 712 runs alone; 712's landing starts a new main run.
- 14:57 UTC, next batch after 712 (with 714, 667): PR 710 at 064e61148 (main merged; MemberReader recheck pending), PR 679 at 0c597de74 (recheck of 704e033c6 pending), PR 682 at 8c230b81 (recheck passed; needs main merged).
- 18:40 UTC: PR 715 merged (713c5da2, by hand: its PR run was draft-skipped, the dispatch run 51822144525 was green on all three required checks). PR 714 + 710 batch (branch claude/project-thread-hbx1gz-identity-ext, 2287ae7a0) ready, auto-merge armed, CI 51830077611. Cancelled for it: main CI 51819557445 (post-712) and main Exported TLA+ 51830235813. Restart a main run after 714 lands.
