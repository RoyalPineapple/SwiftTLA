# `~Copyable` for resources

**Claim tested.** A lease that "cannot be duplicated" can be a Swift type that the model checker
then need not check. **Result: it maps only partly.**

- Model state cannot hold a `~Copyable` value. The checker stores states in a `Set` and copies
  them to build successors. With `struct State: Hashable { var lease: Lease }`, Swift reports
  "stored property 'lease' of 'Copyable'-conforming struct 'State' has non-Copyable type
  'Lease'", and a `Set<Lease>` fails with "'Lease' does not conform to 'Copyable'".
- What works is the TLA+ idiom: store the resource's location (`holder: Node?`). One field
  cannot name two holders, so "at most one holder" holds by construction and no invariant is
  left for TLC to check. That is already a type-level proof, and it needs no new language
  feature.
- Inside a step body, a `~Copyable` lease in hand does prove "no duplication" for that body.
  Handing it to two nodes fails with "'lease' consumed more than once". It does not prove "no
  loss": Swift's noncopyable types are affine, so `revoke` drops the lease and compiles. Losing
  the lease stays TLC's job, as a deadlock or a liveness property.

`swift run NoncopyableProbe`: 13 states, 4 of them with the lease lost. The counts are worked
out by hand in `main.swift`.

The real use of `~Copyable` in SwiftTLA is in application-facing handles: the typestate
`Session` and the effect session. It is not useful in model state.
