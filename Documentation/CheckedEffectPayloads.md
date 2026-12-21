# Checked values in effect payloads

An output is the author’s enum value at the instant of the call. For example,
`outputs.send(batch: batch)` captures the whole batch. A later write to
`batch.items` leaves the message unchanged. A refused attempt publishes nothing.

## Values and identity

The gate resolves file-level types across the source target. It reads case
parameters with the state type reader and uses their declared types to check the
arguments, including empty collections and `nil`. The checked expression names
the case by index and holds its arguments in declaration order.

The generated Swift binding constructs the enum for delivery and captures the
same arguments as state values for comparison, projection and wiring. This works
for output enums that declare only `Sendable`. The case name, argument labels
and each field’s state equality and hash determine identity. Arrays preserve
order and duplicates. Sets and dictionaries ignore insertion order.

## Delivery

A standalone snapshot records the ordered requests of the arriving step. A
step with no requests clears them. An arrival claim such as `wasOnlyRequest`
compares the value with that list. A composed member hands its requests to the
system once and clears its copy.

Gate resolves the `@Outputs(of:)` declaration against the owned property or
linked door and records the named cases to drop. The member reader binds the
handler's output parameter and the speaker ID for copies to locals in the
checked statements. Native generation uses the same handler information.

- **Owned** binds the output and runs the handler in the emitting step. It
  adds no storage or intermediate state.
- **Linked** appends retained outputs to a bounded FIFO. A separate parent
  step binds the head, removes it and runs the handler. Queue capacity can
  delay a step that emits retained outputs. Only a successful step
  commits the changes.

An explicit named case that ignores every payload and whose only statement
is `break` drops the output before enqueue. The output arguments still
evaluate in the sender, so a dropped payload can trap. TLAExport retains the
definedness obligation even when the value never enters a queue. A default
arm or a payload-dependent match still allows the output to be queued.

The route tests use authored `@Owned`, `@Linked` and `@Outputs(of:)`
declarations through Gate.

## TLA+ and evidence

The writer builds a sequence of single-field records with TLAPlusSyntax.
A queued batch is `<<[send |-> [batch |-> [items |-> <<1, 1, 2>>]]]>>`.
A stop message is `[stop |-> <<>>]`. A switch tests the record’s domain before
selecting the case. Overloads also test the domain of the argument record.

Each sender fires once with either `[1, 2]` or `[2, 1]` and sets the same
flag. The receiver starts empty and saves the exact payload.

| Model | Hand derivation | States |
| --- | --- | ---: |
| Standalone array or batch | Initial plus two distinct arrivals | 3 each |
| Owned batch | Initial plus two receiver values | 3 |
| Linked batch, capacity one | Initial plus two queued inputs, two queued outputs and two delivered | 7 |

`CheckedPayloadTests` checks the native snapshots, deliveries and formal
projections. `CheckedOutputTLCTests` compares pinned TLC’s initial state and
labeled edges with independently written expectations. Dropping the last
element and duplicating it both preserve the count and change the edges.
