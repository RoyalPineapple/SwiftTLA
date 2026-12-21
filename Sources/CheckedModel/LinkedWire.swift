/// One physical queue of a system, before expansion by live copy ID.
/// An output with a handler carries both authored events and directed replies.
package enum LinkedWire: Equatable, Sendable {
    case output(String)
    case input(String)
    case reply(String)

    /// Handler order determines the output wires. Inputs and dedicated replies
    /// follow member order. A sibling type may resolve a potential reply only
    /// when Swift binds its generated machine.
    package static func layout(handlers: [String], inputs: [String], replies: Set<String>) -> [Self] {
        let dedicated = replies.subtracting(handlers)
        return handlers.map(Self.output) + inputs.map(Self.input) + inputs.filter(dedicated.contains).map(Self.reply)
    }
}
