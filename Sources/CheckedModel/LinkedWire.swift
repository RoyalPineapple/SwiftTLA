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

    /// One Delivery tag per physical wire. The gate stores the projected role
    /// ($service), while the native owner names the same endpoint service.
    package var deliveryCase: String {
        let handle = role.hasPrefix("$") ? String(role.dropFirst()) : role
        switch self {
        case .input: return "sentTo_" + handle
        case .output, .reply: return handle + "Output"
        }
    }

    /// One resolved initializer argument. A declaration macro can bind a
    /// sibling by name but only Swift can read its generated requirement usage.
    package struct Binding {
        package enum Use { case oneWay, awaited, sibling }
        package let caller: String
        package let requirement: String
        package let target: String
        package let use: Use

        package init(caller: String, requirement: String, target: String, use: Use) {
            self.caller = caller
            self.requirement = requirement
            self.target = target
            self.use = use
        }
    }

    package struct Layout {
        package let wires: [LinkedWire]
        package let bindings: [Binding]
        package let sources: [String: [Binding]]
        package let calls: Set<String>
        package let callers: Set<String>

        package init(members: [String], handlers: [String], hasOwnSteps: Bool,
                     bindings: [Binding], calls: Set<String>) {
            self.bindings = bindings
            self.calls = calls
            let byTarget = Dictionary(grouping: bindings, by: \.target)
            sources = byTarget
            let inputs = members.filter { hasOwnSteps || byTarget[$0] != nil }
            let returning = bindings.lazy.filter { $0.use != .oneWay }.map(\.target)
            callers = calls.union(returning).intersection(inputs)
            let dedicated = callers.subtracting(handlers)
            wires = handlers.map(LinkedWire.output) + inputs.map(LinkedWire.input) + inputs.filter(dedicated.contains).map(LinkedWire.reply)
        }
    }
}
