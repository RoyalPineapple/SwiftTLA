/// Explores `transfer` and `revoke` from a state where `a` holds the lease, with epochs bounded at 3.
/// Rejected spellings, recorded from Swift 6.4.3 (see README.md):
///
///     give(lease, to: .a, in: &next); give(lease, to: .b, in: &next)   // 'lease' consumed more than once
///     struct State: Hashable { var lease: Lease }                     // stored property 'lease' of
///                                                                     // 'Copyable'-conforming struct ...
///     let leases: Set<Lease>                                          // 'Lease' does not conform to 'Copyable'

let start = State(holder: .a)
var seen: Set<State> = [start]
var queue = [start]
while let state = queue.popLast() {
    let successors = Node.allCases.compactMap { Steps.transfer(state, to: $0) } + [Steps.revoke(state)].compactMap { $0 }
    for next in successors where next.epoch <= 3 && seen.insert(next).inserted { queue.append(next) }
}
// The state has one holder field, so "at most one holder" holds by construction in every state: there is
// no invariant left for TLC to check. Losing the lease is reachable (holder == nil), and nothing in the
// types prevents it. By hand: epoch 0 has (a) and (none); epoch 1 has b, c, none; epochs 2 and 3 have
// a, b, c, none each: 13 states, 4 of them without a holder.
let lost = seen.filter { $0.holder == nil }.count
print("states \(seen.count), states with the lease lost \(lost)")
precondition(seen.count == 13 && lost == 4, "unexpected counts")
print("probe: all results as expected")
