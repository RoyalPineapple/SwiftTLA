/// One physical queue of a system, before expansion by live copy ID.
/// An output with a handler carries both authored events and directed replies.
package enum LinkedWire: Equatable, Sendable {
    case output(String)
    case input(String)
    case reply(String)

    package var role: String {
        switch self {
        case .input(let role), .output(let role), .reply(let role): role
        }
    }

    /// The macro knows the candidate services. Swift binds each sibling's
    /// result capability at its declaration. The module reader knows it here.
    package static func layout(
        members: [String], handlers: [String], hasOwnSteps: Bool,
        injected: Set<String>, calls: Set<String>, canReply: Set<String>
    ) -> (wires: [Self], callers: Set<String>) {
        let inputs = members.filter { hasOwnSteps || injected.contains($0) }
        let callers = calls.union(injected).intersection(canReply).intersection(inputs)
        let dedicated = callers.subtracting(handlers)
        let wires = handlers.map(Self.output) + inputs.map(Self.input) + inputs.filter(dedicated.contains).map(Self.reply)
        return (wires, callers)
    }
}
