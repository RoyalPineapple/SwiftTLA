/// What a model's actions and `@Outputs` methods say and call. An owned member's output is taken by its `@Outputs`
/// method inside the step that makes it, so owned members whose outputs answer each other without end never finish a
/// step. The graph finds them output by output: a request and its answer end, and are not refused.
///
/// This is the one owner of that rule. `@TLAModel` writes each model's graph as `_swiftTLAOutputGraph`, and the
/// checker refuses a loop before a model is checked or run; the gate (`SwiftTLAGateCore`) builds the same graph from
/// the whole module, so the build plugin refuses the loop at build time, at the line of the `@Outputs` case.
/// Imports nothing, so the runtime and the gate can both hold it.
public struct OwnedOutputGraph: Sendable {
    /// A call to an action of an `@Owned` member.
    public struct Call: Sendable {
        public let member: String
        public let action: String

        public init(member: String, action: String) {
            self.member = member
            self.action = action
        }
    }

    /// The outputs a method says and the owned members' actions it calls, also through the model's own methods.
    public struct Reach: Sendable {
        public let emits: [String]
        public let calls: [Call]

        public init(emits: [String], calls: [Call]) {
            self.emits = emits
            self.calls = calls
        }
    }

    /// One case of an `@Outputs` method: the outputs it names (nil for `default:`), and where it is written.
    public struct Arm: Sendable {
        public let cases: [String]?
        public let reach: Reach
        public let file: String
        public let line: Int

        public init(cases: [String]?, reach: Reach, file: String, line: Int) {
            self.cases = cases
            self.reach = reach
            self.file = file
            self.line = line
        }
    }

    /// The `@Outputs` method of an owned member.
    public struct Handler: Sendable {
        public let member: String
        public let method: String
        public let arms: [Arm]

        public init(member: String, method: String, arms: [Arm]) {
            self.member = member
            self.method = method
            self.arms = arms
        }

        func arm(for output: String) -> Arm? {
            arms.first { $0.cases?.contains(output) == true } ?? arms.first { $0.cases == nil }
        }
    }

    public let model: String
    /// Every output the model says anywhere.
    public let outputs: [String]
    public let actions: [String: Reach]
    public let handlers: [Handler]
    /// The graphs of the owned members, by property.
    public let members: [String: @Sendable () -> OwnedOutputGraph]

    public init(model: String, outputs: [String], actions: [String: Reach], handlers: [Handler],
                members: [String: @Sendable () -> OwnedOutputGraph]) {
        self.model = model
        self.outputs = outputs
        self.actions = actions
        self.handlers = handlers
        self.members = members
    }

    /// One output of an owned member arriving at the case of the model's method that takes it.
    private struct Visit: Equatable {
        let member: String
        let output: String
        let arm: Arm
        let call: Call?

        static func == (lhs: Visit, rhs: Visit) -> Bool { lhs.member == rhs.member && lhs.output == rhs.output }
    }

    /// Owned members whose outputs answer each other without end: each output, the `@Outputs` case that takes it,
    /// and the call that says the next one, in the author's words.
    public struct Loop: Error, Sendable, CustomStringConvertible {
        /// The model whose `@Outputs` methods close the loop.
        public let model: String
        /// Where the loop is first taken: the `@Outputs` case of `model` that takes its first output.
        public let file: String
        public let line: Int
        public let message: String

        public var description: String { message }
    }

    /// Refuses owned members whose outputs answer each other without end, here or inside an owned member.
    public func refuseLoops() throws(Loop) {
        for (_, member) in members.sorted(by: { $0.key < $1.key }) { try member().refuseLoops() }
        for handler in handlers {
            guard let graph = members[handler.member]?() else { continue }
            for output in graph.outputs {
                guard let arm = handler.arm(for: output) else { continue }
                var path = [Visit(member: handler.member, output: output, arm: arm, call: nil)]
                _ = try outputs(of: arm.reach, path: &path)
            }
        }
    }

    /// The outputs `action` may say, with every owned member's output it causes taken by the model's methods.
    public func outputs(of action: String) throws(Loop) -> Set<String> {
        var path: [Visit] = []
        return try outputs(of: actions[action] ?? Reach(emits: [], calls: []), path: &path)
    }

    private func outputs(of reach: Reach, path: inout [Visit]) throws(Loop) -> Set<String> {
        var said = Set(reach.emits)
        for call in reach.calls {
            guard let graph = members[call.member]?(),
                  let handler = handlers.first(where: { $0.member == call.member }) else { continue }
            for output in try graph.outputs(of: call.action).sorted() {
                guard let arm = handler.arm(for: output) else { continue }
                let visit = Visit(member: call.member, output: output, arm: arm, call: call)
                if let start = path.firstIndex(of: visit) {
                    throw loop(Array(path[start...]) + [visit])
                }
                path.append(visit)
                said.formUnion(try outputs(of: arm.reach, path: &path))
                path.removeLast()
            }
        }
        return said
    }

    /// The loop, in the author's words: each output, where the method takes it, and the call that says the next one.
    private func loop(_ visits: [Visit]) -> Loop {
        let steps = visits.dropLast().enumerated().map { index, visit in
            let next = visits[index + 1]
            let call = next.call.map { "calls \($0.member).\($0.action)()" } ?? "calls on"
            return "\(visit.member) says .\(visit.output), taken at \(visit.arm.file):\(visit.arm.line), which \(call)"
        }
        let last = visits[visits.count - 1]
        return Loop(model: model, file: visits[0].arm.file, line: visits[0].arm.line,
            message: "In \(model), owned members answer each other without end: "
            + steps.joined(separator: "; ") + ", which says .\(last.output) again. Every step would run forever. "
            + "Break the loop, or make one of the members @Linked so its answer is a step of its own.")
    }
}
