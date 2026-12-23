# SplitCheck prototype

Check a composed system one model at a time. At each linked wall, the neighbour is replaced by a **stand-in
generated from its code**, and the neighbour itself is checked against **any sender**. Any finding from a piece is
**replayed against the real system**; if the replay fails, the claim is **checked in full**. Not product code.

Background: the reduction study, https://claude.ai/artifact/7fF7HPvGk2dBEzXzkTPHuL (sections 3 to 6).

## Law

Anything that compiles should work. A split check may say *held* only when the soundness argument below covers it;
otherwise it says *checked in full* (or *not decided*) and why. Never a false *held*, never a false *violated*.

## Pieces of one wall

A wall is `@Linked(capacity: c) var m = M()` in a holder `H` (the holder may also pass it to owned members, as
`Counter(kitchen: \Self.$kitchen)`). The generator `split-gen` reads the module's Swift source (SwiftSyntax) and
writes three ordinary SwiftTLA files into `Systems/<Name>/Split/`:

1. **`MStandIn`** — a copy of `M` that keeps only what can leave it.
   - *Kept fields*: the smallest set closed under data flow that contains every field read in the payload of an
     `outputs.x(...)` call, in the payload of a `$link.send(...)` to a kept member, or in a value assigned to a kept
     field (including through local `let`s, pattern bindings such as `case .cooking(let slip)`, and arguments).
     Control flow does not keep a field.
   - *Dropped fields*: all others. Also dropped: linked members of `M` whose `@Outputs(of:)` handler only writes
     dropped fields, together with that handler and every `send` to them.
   - Statements that only write dropped fields or send to dropped members are removed.
   - `if c { A } else { B }` where `c` reads a dropped field: if both branches are now empty, remove it; otherwise
     replace `c` with `try #oneOf([true, false])` and keep the branches. `switch` over a dropped value: each case
     becomes a branch of a nested `#oneOf` choice. Loops over dropped state: refuse the wall (fall back to full).
   - `try #when(c)` where `c` reads a dropped field: removed (the step may run more often). Record it: the
     wall then needs a liveness fallback for that step (see Liveness).
   - Kept as written: `@Outputs` enum, nested non-model types, actions, processes, steps, fairness marks.
   - Not copied: `M`'s own claims (they are checked on M's side).
   - Header comment lists each dropped field and each replaced site with `file:line` and the original text, and
     each replaced condition carries `// file:line original` on its line.
2. **`HWith<M>StandIn`** — a copy of `H` and of every model in `H` that names `M` (for example `Counter`), renamed with
   the suffix `With<M>StandIn`, with `M` replaced by `MStandIn` (types, `M.Call`, initialisers). Claims kept.
3. **`MHarness`** — the real `M`, held `@Owned`, fed by any sender and drained by a fair taker:
   - `enum Message` with one case per public `@Action` of `M` (same labels and payload types).
   - `door: [Message]` (at most `c`), `waitingOutputs: Int` (at most `c`), `deliveredParity: Bool`,
     `senderBrokeAGuard: Bool`.
   - One `@Action send<Action>(…)` per message, unfair, `#when(!senderBrokeAGuard && door.count < c)`. Parameter
     domains as in `M` (types that are `CaseIterable`/`Bool`, or the same `@In`).
   - `@Fair @Action deliver()`: switch on `door[0]`; for each case, first the leading `#when` guards of the `M`
     action with `self.` fields qualified as `m.` and parameters bound from the payload, then `door.remove(at: 0)`,
     flip `deliveredParity`, then `try m.action(...)`.
   - `@Fair @Action setAsideRefused()`: true when the front message fails one of those guards; sets
     `senderBrokeAGuard` (the run stops sending and delivering).
   - `@Outputs(of: \Self.m)`: `#when(waitingOutputs < c)`, then `waitingOutputs += 1` (every output case).
   - `@Fair @Action takeOutput()`: `#when(waitingOutputs > 0)`, `waitingOutputs -= 1`.
   - Claim `@AlwaysEventually var everyMessageLeavesTheDoor: TotalMap<Bool, Bool>` =
     `senderBrokeAGuard || door.isEmpty || deliveredParity != parity` (if deliveries stop with a message waiting,
     the parity stops changing and one of the two entries stays false).

`Systems/SmallDeli/Split/` holds the expected output for the small deli, written by hand. The generator must
produce the same models (formatting may differ).

## Where each claim is checked

| Claim | Checked in |
| --- | --- |
| `H`'s claims and claims of models `H` owns | `HWith<M>StandIn` |
| `NoUnacceptedMessage` on the wall (the guards the stand-in kept) | `HWith<M>StandIn` |
| `M`'s claims and claims of models inside `M` | `MHarness` |
| `everyMessageLeavesTheDoor` (the stand-in's door promise) | `MHarness` |

A system with several walls: split one wall at a time (the prototype handles one wall per system; more walls are
future work and fall back to full).

## Soundness argument (safety)

1. The stand-in has every behaviour of `M` at its wall, with any sender: it keeps every value that leaves `M` and
   every guard over those values, and replaces the rest by free choice. So anything `H` can see from `M`, it can
   see from the stand-in.
2. Hence a safety claim of `H` that holds against the stand-in holds against `M`. Also: if `H` never sends a
   message the stand-in refuses, it never sends one `M` refuses (same guards, same kept values).
3. The harness sends every message any sender could send, except those `M` refuses, which (2) shows `H` never
   sends. So every behaviour of `M` inside the real system is a behaviour of the harness, and `M`'s safety claims
   that hold in the harness hold in the system.
4. No step assumes what it proves: (1) needs nothing; (2) uses (1); (3) uses (2).

Holes the red team must try: anything that breaks (1) (a dropped field that still affects outputs, for example
through timing, a guard, a refusal, a queue being full, `#choose`, a process position), anything that breaks (3)
(the harness taking inputs at different times than a linked `M`, because an owned member blocks its holder's
inputs while its process can run), wrong claim assignment, and nesting.

## Liveness

- The stand-in keeps `M`'s fairness marks. That is sound only if the real `M` really takes each fair step the
  stand-in is forced to take. The harness proves this for the door (`everyMessageLeavesTheDoor`).
- A fair step whose `#when` lost a dropped condition: the stand-in promises more than `M` may give. The prototype
  does not split liveness claims of `H` across such a wall: they are checked in full.
- Findings on liveness claims are not replayed: they go straight to a full check.

## Replay and fallback (SplitCheckKit)

- A safety finding in a piece: take the shortest run in that piece (own breadth-first search over the generated
  machine's `successors()`), project each state to the fields that piece shares with the full system
  (`describeFieldsForReport` names), and search the full system for a run with the same sequence of projected
  states (stuttering allowed). Found: report it as real, with that run. Not found: check the claim in full.
- A piece that could not be generated (a refused wall) or a liveness finding: check in full.
- Every report row says where the claim was decided: *split (H side)*, *split (M side)*, *replayed*, *full*.

## Comparison

Every system also runs a full `#check` when it finishes within the limit, and the test fails if any split verdict
differs from the full one. Planted bugs: each system has variants that must be found, by the split or by the
fallback, and variants that must hold.
