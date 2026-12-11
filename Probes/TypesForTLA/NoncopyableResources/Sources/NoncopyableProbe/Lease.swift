/// A lease that cannot be duplicated, as a Swift type, and the same lease as a TLA+-style location.

/// The resource as a value in hand. `~Copyable`: no line of Swift can make two of it.
struct Lease: ~Copyable, Sendable {
    let epoch: Int
}

/// Where the model keeps the lease between steps. `State` must be `Hashable` and copyable: the checker
/// stores every state in a set and copies it to build successors. So the state stores the lease's
/// LOCATION, which is copyable, and one field means one holder. That field is the type-level proof
/// TLA+ already uses: `holder \in Node \cup {None}` cannot name two nodes.
enum Node: Int, CaseIterable, Hashable, Sendable { case a, b, c }

struct State: Hashable, Sendable {
    var holder: Node?
    var epoch = 0
}

/// A step body that moves the lease. Inside the step the lease is `~Copyable`, so a body that tried to
/// hand the same lease to two nodes does not compile ("'lease' consumed more than once"). That proves
/// "at most once" for this body. It does not prove "exactly once": Swift's noncopyable types are affine,
/// so a body may drop the lease (see `revoke`), and losing the lease is what TLC still checks, as a
/// deadlock or a liveness property.
enum Steps {
    /// Take the lease out of the state. The state is left with no holder.
    static func take(_ state: inout State) -> Lease? {
        guard state.holder != nil else { return nil }
        state.holder = nil
        return Lease(epoch: state.epoch)
    }

    /// Put the lease back. Consuming: the caller no longer has it.
    static func give(_ lease: consuming Lease, to node: Node, in state: inout State) {
        state.holder = node
        state.epoch = lease.epoch + 1
    }

    static func transfer(_ state: State, to node: Node) -> State? {
        var next = state
        guard let lease = take(&next), state.holder != node else { return nil }
        give(lease, to: node, in: &next)
        return next
    }

    /// Compiles: a noncopyable value may be dropped. The type proves no duplication, not no loss.
    static func revoke(_ state: State) -> State? {
        var next = state
        guard take(&next) != nil else { return nil }
        return next
    }
}
