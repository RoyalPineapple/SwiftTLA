# Exported `TypeOK`

**Claim.** The export can write a `TypeOK` invariant from the resolved type of every state
variable, the same types the emitter gives the generated Swift. Swift's type checker has proved
that the generated machine keeps those types. TLC then checks that the rendered `Init` and
`Next` keep them too. It is an independent check of the translation that does not depend on
whether the author wrote any invariant.

`swift run TypeOKProbe` prints the `TypeOK` for HourClock, for `KeyedClosure<Key>`'s state, and
for a record/enum/dictionary layout. `TypeOK.swift` maps every case of `CompiledValueType` that
a state variable can have to a predicate. It renders predicates, not sets: `Seq(Int)`,
`SUBSET Int` and partial functions are infinite or exponential sets, but checking that one value
belongs to one of them is linear in the value's size. Shape checks come first, so TLC's
left-to-right `/\` never reads a field that is not there.

## For the coordinator (TLC on the Mac)

`tlc/` holds two hand-rendered modules with the probe's `TypeOK`:

- `HourClockTypeOK.tla`: expected 12 distinct states, no violation.
- `HourClockMistranslated.tla`: the rendered step has lost its `+ 1`. The model has no invariant
  of its own, so without `TypeOK` TLC passes with 13 states. With `TypeOK` the expected result is
  "Invariant TypeOK is violated" at `hour = 0`.

The cost to TLC is one predicate per distinct state, linear in the state's size. Successor
generation evaluates every action, so this cost is small next to it. It has not been measured
here.
