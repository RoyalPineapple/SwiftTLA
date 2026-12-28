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
    package struct Binding: Sendable {
        package enum Use: Sendable { case oneWay, awaited, sibling }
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

    /// One physical receiver for each linked declaration, before expanding a
    /// family by copy ID. Aliases contribute callers, not another queue pair.
    package struct Endpoint: Sendable {
        package let role: String
        package let receives: Bool
        package let publishes: Bool
        package let answers: Bool
    }

    /// The binding target is the declaration, never the receiver type, its
    /// initial value or its place in a list of clients. Keep forwarded
    /// requirements too: their storage belongs to an enclosing holder.
    package struct Routes: Sendable {
        package let bindings: [Binding]
        package let sources: [String: [Binding]]

        package init(_ bindings: [Binding]) {
            self.bindings = bindings
            sources = Dictionary(grouping: bindings, by: \.target)
        }
    }

    package struct Layout {
        package let routes: Routes
        package let calls: Set<String>
        package let endpoints: [Endpoint]
        package let wires: [LinkedWire]

        package init(members: [String], handlers: [String], hasOwnSteps: Bool,
                     routes: Routes, calls: Set<String>) {
            self.routes = routes
            self.calls = calls
            let handled = Set(handlers)
            endpoints = members.map { role in
                let incoming = routes.sources[role] ?? []
                let receives = hasOwnSteps || !incoming.isEmpty
                let addressed = calls.contains(role) || incoming.contains { $0.use != .oneWay }
                return Endpoint(role: role, receives: receives, publishes: handled.contains(role),
                                answers: receives && addressed)
            }
            // Preserve declaration order within each kind of scheduling site.
            // Events and directed replies share the publication FIFO.
            wires = handlers.map(LinkedWire.output)
                + endpoints.filter(\.receives).map { .input($0.role) }
                + endpoints.filter { $0.answers && !$0.publishes }.map { .reply($0.role) }
        }
    }
}
