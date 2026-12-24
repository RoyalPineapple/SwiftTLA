# Handing checking by pieces to the composed Checker

Paused 24 Dec 2026: SplitCheckKit walks today's checker (SystemMachine), which is being replaced. Nothing more is
built here until the composed Checker exists. Last state: 296 claim rows, 72 held by pieces, 0 mismatches with the
full check (RESULTS.md).

## Carries over unchanged
- **The rules:** DESIGN.md: premises P0 to P3, assumptions A1 to A5, the claim-kind table, rules R1 to R14, rounds for
  eventually claims. The soundness argument is owned by "Prove our checks are sound" (project files
  soundness/ARGUMENT.md).
- **The generator** `split-gen` (Sources/SplitGenCore): reads Swift source with SwiftSyntax and writes ordinary
  `@TLAModel` files. It doesn't touch the checker. 29 unit tests plus the deli golden.
- **The tests:** every folder under `Systems/`: 5 systems with 16 planted bugs, red-team systems, catalog ports,
  attack630. Each folder's full-check verdicts are the baseline a rebuilt kit must reproduce, and each attack pins
  the premise that must fail.
- **The cost design:** COST.md (the harness as a generated stand-in of the holder).

## Rebuilt on the composed Checker
SplitCheckKit's internals: replay, the premise checks P1/P3 (graph walks), the sweep after a first finding, and the
field projection. Today they read `SystemMachine.successors()`, `describeFieldsForReport`, `RecordedTurn` and
`_acceptsArguments`.

## Five things the composed Checker needs to offer
1. **Tell an input from a model's own step,** for every step, from outside. Today only the underscored
   `ActorMachine._acceptsArguments`, and a model with no inputs doesn't conform.
2. **A graph walk with stable field names:** today a model's own fields become `role.self.x` only when it holds
   members, so dropping a member renames its holder's fields.
3. **Dropped outputs visible from outside:** `SystemLink.dropped` is internal (LinkedTopology.swift:35), and a dropped
   output leaves no event in a recorded turn. The kit reads the holder's source instead.
4. **Keep checking past the first finding:** `#check` stops and leaves other claims undetermined; the kit walks the
   graph again to decide them.
5. **Entry points for rounds:** choose the subset of fairness conditions to assume, check a temporal condition the
   caller builds, start a machine from any state (with process positions), and match steps across models by name.
   (DESIGN.md, "What rounds need from the library".)
