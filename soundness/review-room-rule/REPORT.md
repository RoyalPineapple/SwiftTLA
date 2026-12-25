# When is a wait for mailbox room a finding? Stuck-set rule study

Non-author study, 25 Dec 2026. No repo changes, nothing pushed.

Versions checked:
- **main** `98798ab48`.
- **shapes** `66c82c9e5` (head of `claude/project-thread-o53tkt-shapes`). Its export is the one behind the reported
  L_PingT problem. My L_PingT export there is identical to `soundness/room-circle/L_PingT.tla`.
- `66cd1e467` (room-circle branch, not on shapes) was read only, through `review-linked-copies/RECHECK-66cd1e467.md`.

Everything is under this folder:
- `models/`: the Swift probes.
- `out-main/`, `out-shapes/`: the exports, TLC outputs, and the rule modules `RoomDef_*.tla` and `RoomG_*.tla`.
- `tools/`: `gen.py` writes the rule modules; `graph.py` computes the ground truth; `room.sh` and `tlc.sh` run them.
- `check/`: the `#check` reports.
- `cost/`.

For per-probe graph numbers, `graph-all.txt` and `room-main-copies.txt` are authoritative. `room-main.txt` holds early
runs from before a parser fix.

## Short answer

1. **Read the proposed rule per mailbox, not per owner.** Read per owner, it gives false alarms.
   - **Ran:** `out-shapes/L_Drain/OwnerRule_L_Drain.tla` fails at depth 6 on a wait that always clears.
   - Why: the top model owns `a_outbox` and `b_outbox`. A blocked `aSaid` does not stop `bSaid`. The composer and
     `LinkedActor` both try each delivery on its own.
2. **Per mailbox, with each mailbox's room need fixed per front message, the rule is sound on every probe:**
   - zero false alarms;
   - flagged sets never shrink (`StaysStuck`, checked by TLC);
   - every flagged state is one from which some message is never delivered on any path (`graph.py`).
3. **It is not complete.** Three things escape any state predicate:
   - starvation where room never comes but the system never stops (L_Starve3);
   - a busy guard that never clears (L_BusyForeverB);
   - copy sends whose target or count depends on holder state (C_Cond, C_Target, C_PingOnce).
   With the exact, state-dependent need, the rule is **unsound** for that last group: it flags waits that a `tick` or
   another copy's handler clears.
4. **Today, main and shapes give a wrong "held" on most real circles. So does `#check`.**
   - **TLC on main** passes all 19 probes it exports. Main has no `NoStuckMailbox` and sets `CHECK_DEADLOCK FALSE`.
   - **TLC on shapes** passes L_PingT, L_Tri, O_PingT, L_Await, L_Cond, L_BusyOnce and L_PingOnce. Each can really get
     stuck.
   - **TLC on shapes, copies:** NoUnacceptedMessage fails every copies probe, including three where every wait clears
     (C_Drain, C_Target, C_Cond).
   - **`#check` (shapes)** says held on L_PingOnce and C_PingOnce, which do jam. Its `neverIdle` fires on the other
     circles only because of an endless one-token ping-pong, not because of the jam.

## The rule as an invariant

For a mailbox `k`:
- `Q(k)` is its queue.
- `Need(k,j)` is the room that the step taking `k`'s front reserves in mailbox `j`.
- `Room(k,j)` applies the export's admission rule (the empty-mailbox clause, and `k`'s own front not counted).
- `Lacks(k,j) == Need(k,j) > 0 /\ ~Room(k,j)`.

```tla
RECURSIVE Shrink(_)
Shrink(S) == LET T == {k \in S : Len(Q(k)) > 0 /\ \E j \in S : Lacks(k, j)} IN IF T = S THEN S ELSE Shrink(T)
StuckSet   == Shrink(Boxes)            \* greatest fixed point, iterated down from all mailboxes
NoStuckSet == StuckSet = {}
```

How the checks were done:
- `NoStuckSubset` writes the same rule as a search over `SUBSET Boxes`. TLC checked that `SameRule` holds on every probe.
- `RoomBlocks` and `RoomExplains` check that my `Need` table matches the export's guards.
  - `RoomBlocks`: a box that lacks room cannot run.
  - `RoomExplains`: a box that cannot run lacks room, unless a busy guard or a refusal holds it.
- `StaysStuck == [][\A k \in StuckSet : (k \in StuckSet)']_vars` is checked as an action property.
- Ground truth comes from `graph.py` on TLC's `-dump dot`. It marks box `k` in state `s` as "never" when no path from `s`
  takes `k`'s front. A removal of the copy does not count as a take.

What `Need` must be for the rule to be sound:
- **Plain `@Linked`, and owned-holder links (shapes):** the export reserves the handler's or receive's static most-sends
  before the step. So `Need` is a constant, and the rule is exact apart from liveness cases.
  - It applies per step, not per message. On shapes `memberSaid` reserves room even for an awaited answer it only
    stores, and `m_receive` reserves for a `tap` that says nothing.
- **Copies:** room is checked on the copy actually named, after the step chose it (`ms_outbox_takes`, the composer's
  `after`, the runtime's `LinkCopyRoom`). `Need` is therefore state-dependent.
  - Count it only when the target and the send are fixed by the front message, for example
    `$ms[id]?.send(...)` from the handler's `from id`.
  - Otherwise count 0. That is sound but can miss (C_PingOnce: 2 states missed).
- **Main:** room is post-checked on what was actually sent, so every `Need` is state-dependent. L_Cond with the exact
  need gives 1 false alarm.

## Probe results

Abbreviations: **NSM** = NoStuckMailbox, **NUM** = NoUnacceptedMessage, **DL** = deadlock checking.

TLC columns are with the exported `.cfg`. "+DL" means `CHECK_DEADLOCK TRUE` was added; it changed nothing except where
shown.

Graph columns: **never** = states where some message is never delivered. **flag/false/miss** = the stuck-set rule with
static needs.

| Probe | What it is | main TLC (+DL) | shapes TLC | never | flag/false/miss | `#check` (shapes) |
|---|---|---|---|---|---|---|
| L_PingT | plain circle m_in↔m_out, plus tick | pass (pass) | **pass** | 2 | 2/0/0 | neverIdle (ping-pong loop, not the jam) |
| L_Ping | same, no tick | pass (**deadlock**) | NSM | 1 | 1/0/0 | neverIdle (loop) |
| L_Drain | transient: a→b, b only listens | pass | pass | 0 | 0/0/0 | held |
| L_Tri | three members a→b→c→a, plus tick | pass (pass) | **pass** | 2 | 2/0/0 | neverIdle (loop) |
| L_Starve3 | ≤3 rings circle a↔b; c's handler taps both | pass (pass) | NSM (on a 4-token jam) | main 24, shapes 36 | main 0/0/24, shapes 16/0/20 | neverIdle (loop) |
| L_Cond | handler sends only `if on`; tick flips `on` | pass | **pass** | main 0, shapes 2 | shapes 2/0/0; main exact need 1/**1**/0 | neverIdle (loop) |
| L_BusyOnce | member busy once (owned step), then L_PingT | pass | **pass** | 4 | 4/0/0 | neverIdle (loop) |
| L_BusyForever | owned spinner never stops; export has no busy guard | pass | pass | 0 | 0/0/0 | neverIdle |
| L_BusyForeverB | same, with the composer/runtime busy guard added by hand | n/a | pass | 2 | 0/0/**2** | n/a |
| L_Await | L_PingT plus a process awaiting `m.ask()` | pass (DL on, pass) | **pass** | main 8, shapes 10 | 8/0/0, 10/0/0 | neverIdle (loop) |
| L_PingOnce | handler answers only the first done | pass | **pass** | main 2, shapes 4 | shapes 4/0/0; main exact 2/0/0, main static 0/0/2 | **held** |
| O_PingT | L_PingT inside an `@Owned` holder | pass | **pass** | 2 | 2/0/0 | neverIdle (loop) |
| C_PingT | copies circle (G_PingT) | pass | NUM d5 | 22 | 22/0/0 | neverIdle (loop) |
| C_Ping | same, no tick | pass (**deadlock**) | NUM d5 | 11 | 11/0/0 | neverIdle (loop) |
| C_Drain | transient over copies | pass | **NUM d5 (false alarm)** | 0 | 0/0/0 | held |
| C_Tri | three copy families in a circle | pass | NUM d7 (on a transient state; the jam is at depth 23) | 2 | 2/0/0 | neverIdle (loop) |
| C_Starve | L_Starve over copies | pass (**deadlock**) | refused by gate (two copy sends) | 16 | 6/0/10 | n/a |
| C_Target | handler rings ms[id] or ys[id] by `first` | pass | **NUM (false alarm)** | 0 | exact 8/**8**/0; static 0/0/0 | neverIdle (loop) |
| C_Cond | copies L_Cond | pass | **NUM (false alarm)** | 0 | exact 13/**13**/0; static 0/0/0 | neverIdle (loop) |
| C_PingOnce | copies L_PingOnce (`answered` shared by all copies) | pass | NUM | 2 | exact 18/**16**/0; static 0/0/2 | **held** |
| C_Remove | C_PingT plus `remove(id)` | pass | NUM | 22 | 22/0/0 (StaysStuck fails by removal) | neverIdle (loop) |
| C_BusyOnce / C_BusyForever | copies holding an owned member | main gate refuses | NUM / pass | 4 / 0 | 4/0/0, 0/0/0 | "copiesNotBuilt" |
| O_CPingT | C_PingT in an owned holder | pass | NUM d5 | 22 | 22/0/0 | neverIdle (loop) |
| L_Self, L_Peers | self link and sibling peer links | refused by both gates ("A required link names a linked model…") | | | | |

**"Wrong held" today:**
- **Main:** every probe whose "never" column is above 0.
- **Shapes TLC:** L_PingT, L_Tri, L_Cond, L_BusyOnce, L_Await, L_PingOnce, O_PingT, L_BusyForeverB, and the starvation
  states of L_Starve3.
- **`#check`:** L_PingOnce and C_PingOnce.

**False alarms today:** shapes NUM on C_Drain, C_Target and C_Cond. This is the transient copy wait already reported in
RECHECK-66cd1e467 finding 1.

On `#check`:
- The states it found match TLC: 16/16 on L_PingOnce.
- Its built-in NUM holds on every copies probe, so it disagrees with the shapes export.
- Its `neverIdle` is a lasso of inside steps. A jam where only an input (`tick`) can run does not trip it.
- L_Await's Swift form was cut down to make it compile: the process can't send on a link. The export accepted the
  original form, which the macro refuses.

## (2) Is the rule exact?

**Sound, proven on every probe with static needs.** `StaysStuck` holds, and false alarms are 0.

The argument:
- A mailbox in S is non-empty, so only its own take can shorten it.
- That take is disabled, because some `j` in S lacks room for a constant need.
- Every other step only appends.
- So S never shrinks, and no front message in S is ever delivered.
- A copy's removal discards S's messages; it does not deliver them. C_Remove: StaysStuck fails, never = flagged = 22.

**Counterexamples to completeness.** In each, some message is never delivered under any schedule, and the rule does not
flag it:
1. **Starvation (L_Starve3, C_Starve).**
   - Three rings circle the four mailboxes of a and b, so `a_in` and `b_in` are never both empty.
   - `cSaid` needs both, so it never runs.
   - Nothing jams. This is liveness: no fairness helps, because the step is never enabled.
2. **Busy guard that never clears (L_BusyForeverB).**
   - The member's owned process loops, so its inbox is never taken.
   - It is not a room wait. TLC's export has no busy guard at all, so TLC delivers the ring that the composer and the
     runtime never deliver. That is a separate export/composer split.
3. **State-dependent copy sends (C_PingOnce, static need).**
   - Both copies jam while `answered` is false.
   - The exact need flags them correctly, but the exact need also gives 16 false alarms: copy 2's handler sets
     `answered` and frees copy 1.

What has no counterexample:
- **Process turns sending into S:** they only append (L_Await, where the process waits forever).
- **Refusals:** NUM catches them.
- **Answers:** a stuck answer is caught. On shapes, though, it is stuck only because the handler-level guard reserves
  room the answer never uses: L_Await, 2 extra states versus main.

An exact "never delivered" check is a graph check:
- For each mailbox, walk back from the edges that take its front.
- Any reachable non-empty state outside that set is a finding.
- Cost: O(mailboxes × (V+E)).
- The composer already holds the whole graph. TLC cannot say this with an invariant.
- It catches all three counterexamples, with no false alarms on C_Target and C_Cond.

## (3) Cost (shapes export, TLC `-workers 1 -continue`)

| Model | States | Exported invariants | + NoStuckSet (iterated) | + NoStuckSubset |
|---|---|---|---|---|
| C_DrainBig (3+3 copies, 12 mailboxes) | 107,422 | 14.6 s | 23.2 s (+59%) | 12,145 states in 150 s, not finished (over 10× slower) |
| L_TriBig (capacity 3) | 10,238 | 1.7 s | 2.1 s | 4.1 s |

Notes:
- Adding NSM costs nothing measurable.
- On L_TriBig the rule finds 2 jam states that NSM misses: tick is enabled there.
- The graph check runs after the search, in time linear in its size.

## (4) The runtime (`LinkedActor`, shapes; read, not run)

What the code does:
- **Plain room:** `hasRoom(_sends)` is checked under the publishing lock before the step. If there is no room, the step
  is not taken and the actor sleeps until a pop wakes it.
- **Copy room:** checked during the step (`roomed`, `LinkCopyRoom`). If there is no room, the step waits.
- **`settle()`:** returns normally once nothing can run ("waits for room that will not come") and throws only on a stop.

What each probe does at runtime:
- **Every jam probe:** the app goes quiet with messages left and the awaiting process suspended. Nothing is reported.
  This covers L_PingT, L_Ping, L_Tri, O_PingT, L_Cond, L_BusyOnce, L_Await, L_PingOnce, and C_* (except C_Remove).
- **L_Cond:** the runtime waits even when `on` is false, as the static reserve says.
- **L_Starve3:** never quiet. It stops with `stillRunning` (the step budget), naming a or b, never c.
- **L_BusyForever:** turns that hold actions run first, so the spinner never yields. It stops with `stillRunning`.
- **L_Drain, C_Drain:** settle with everything delivered.
- **C_Target, C_Cond, C_PingOnce:** resume when the app or another copy changes the target.
- **C_Remove:** `retire()` drops the mailboxes.

Other runtimes:
- **At `66cd1e467`:** a copies-outbox delivery that finds no room stops with `unacceptedMessage`. That includes the
  transient C_Drain state.
- **Main's runtime:** reserves statically, but main's export checks room after the step. So in L_Cond with `on` false,
  main's checker runs the handler while the app waits.

## Recommendation

1. Add `NoStuckSet` per mailbox, with each copy id as its own mailbox, as an export invariant and a composer check, using
   static needs:
   - per step on plain and owned-holder links;
   - on copies, only when the copy is named by the message or `from id` and the send is unconditional.
2. Take the copy room guard out of `*_takes`, so NUM stops reporting transient waits as refusals.
3. Cover starvation, never-clearing busy guards and state-dependent copy sends with an exact never-delivered graph check
   in the composer. Until then, report them as undecided rather than held.
4. Make `#check` report a quiet state with waiting messages, even when an input can still run.
