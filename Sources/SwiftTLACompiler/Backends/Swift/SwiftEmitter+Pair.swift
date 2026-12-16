import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// The members a pair of machines gets beside its checked machine.
///
/// `Interleaving` is the ordinary generated machine of the combined model: the checker walks it, and its actions
/// include the delivery steps. `Machine` is what the application runs: it takes the actions of the two models
/// only, and after each step it runs the waiting deliveries until both queues are empty.
extension SwiftEmitter {
    /// An expression that appends, for each queue that is not empty, the effects that wait in it.
    func waitingMessageReport(_ pair: PairedModelSurface) throws -> String {
        try zip(pair.members, pair.queues).map { member, queue in
            guard let slot = program.layout.variables.first(where: { $0.declaration.name == queue }),
                  case .array(let row)? = program.variableTypes[slot.id] else {
                throw unsupported("missing queue \(queue) of a pair")
            }
            let name = fieldRead("item", type: row, index: 0)
            let sent = String(reflecting: " · \(member.role) sent ")
            return " + (snapshot.\(variable(slot.id)).isEmpty ? \"\" : \(sent) + "
                + "snapshot.\(variable(slot.id)).map { item in \(name) }.joined(separator: \", \"))"
        }.joined()
    }

    func pairedMembers(_ pair: PairedModelSurface) throws -> [DeclSyntax] {
        let owner = model.typeName
        let checked = PairedModelSurface.interleavingName
        let requests = PairedModelSurface.requestsName
        let actions = Dictionary(uniqueKeysWithValues: zip(program.layout.actions.map(\.declaration.name), model.api.actions))
        func action(_ step: String) throws -> GeneratedMachineAPI.Action {
            guard let action = actions[step] else { throw unsupported("missing step \(step) of a pair") }
            return action
        }
        func field(_ name: String) throws -> String {
            guard let field = model.api.variables.first(where: {
                program.layout.variables[$0.id.ordinal].declaration.name == name
            }) else { throw unsupported("missing state field \(name) of a pair") }
            return field.swiftIdentifier
        }
        let queues = try pair.queues.map { name -> String in
            guard let slot = program.layout.variables.first(where: { $0.declaration.name == name }) else {
                throw unsupported("missing queue \(name) of a pair")
            }
            return variable(slot.id)
        }

        // One case for each step of a model, in both directions.
        var toStep: [String] = [], fromStep: [String] = []
        for member in pair.members {
            var cases: [String] = []
            for step in member.steps {
                let api = try action(step.step)
                let visible = api.bindings.filter(\.isPublic)
                guard visible.count == step.payload.count else { throw unsupported("payload of step \(step.step) of a pair") }
                let names = step.payload.indices.map { "_payload\($0)" }
                let authored = zip(step.payload, names).map { ($0.label == "_" ? "" : "\($0.label): ") + "let \($1)" }
                let generated = zip(visible, names).map { $0.argumentPrefix + "let \($1)" }
                let toGenerated = zip(visible, zip(step.payload, names)).map { binding, value in
                    binding.argumentPrefix + value.1
                }
                let toAuthored = zip(step.payload, names).map {
                    ($0.label == "_" ? "" : "\($0.label): ") + $1
                }
                func call(_ name: String, _ arguments: [String]) -> String {
                    "." + name + (arguments.isEmpty ? "" : "(" + arguments.joined(separator: ", ") + ")")
                }
                cases.append("case \(call("`\(step.caseName)`", authored)): return \(call(api.swiftIdentifier, toGenerated))")
                fromStep.append("case \(call(api.swiftIdentifier, generated)): return .\(member.role)(\(call("`\(step.caseName)`", toAuthored)))")
            }
            toStep.append("""
            case .\(member.role)(let action):
                switch action {
                \(cases.joined(separator: "\n"))
                \(member.steps.count == member.actionCaseCount ? "" : "default: throw SwiftTLA.GeneratedMachineError.noMatchingSuccessor")
                }
            """)
        }
        let deliveries = try pair.deliverySteps.map { "." + (try action($0)).swiftIdentifier }
        let states = try pair.members.map { member in
            let fields = try member.fields.map {
                "\($0.name): \(checked.lowercasedFirst).state.\(try field($0.variable))"
            }.joined(separator: ", ")
            return "\(member.role): \(member.typeName).\(member.stateType)(\(fields))"
        }.joined(separator: ", ")

        var declarations = try nativeDeclarations("""
        /// An action of one of the two models. A delivery is not an action: the pair runs it.
        public enum Action: Hashable, Sendable {
            \(pair.members.map { "case \($0.role)(\($0.typeName).Action)" }.joined(separator: "\n"))
        }
        /// The state of both models.
        public struct State: Hashable, Sendable {
            \(pair.members.map { "public let \($0.role): \($0.typeName).\($0.stateType)" }.joined(separator: "\n"))
        }
        """)
        let effectMembers = pair.members.filter(\.hasEffects)
        if !effectMembers.isEmpty {
            func family(_ member: PairedModelSurface.Member) -> String {
                member.role == pair.first.role ? "_PairFirstEffectFamily" : "_PairSecondEffectFamily"
            }
            // Resolve the nested model in the pair's scope. Inside Requests, Receiver is the tuple alias.
            let families = effectMembers.map { member in
                "public typealias \(family(member)) = \(member.typeName).\(member.stateType).Effects"
            }.joined(separator: "\n")
            // A tuple element escapes, so a receiver that is a closure can be kept. A model without effects has `Void`.
            let receiver = "(" + pair.members.map {
                "\($0.role): " + ($0.hasEffects ? "\(family($0)).Receiver" : "Swift.Void")
            }.joined(separator: ", ") + ")"
            func routes(_ body: (PairedModelSurface.Member, String) -> String) -> String {
                effectMembers.map { member in
                    let prefix = PairedMachines.unwiredSignature(role: member.role, signature: "")
                    return """
                    if row.signature.hasPrefix(\(String(reflecting: prefix))) {
                        let own = SwiftTLA.TransitionEffectObservation(
                            signature: Swift.String(row.signature.dropFirst(\(prefix.count))), arguments: row.arguments)
                        \(body(member, prefix))
                    }
                    """
                }.joined(separator: "\n")
            }
            declarations += try nativeDeclarations("""
            \(families)
            /// The effects of both models that no wire delivers. Each goes to its own model's receiver.
            /// The receivers are a tuple with one element for each model, named after its role.
            public struct \(requests): SwiftTLA.TransitionEffects {
                public init() {}
                public typealias Receiver = \(receiver)
                public static func describe(_ row: SwiftTLA.TransitionEffectObservation) throws -> Swift.String {
                    \(routes { member, prefix in "return \(String(reflecting: prefix)) + (try \(family(member)).describe(own))" })
                    throw SwiftTLA.TransitionEffectError.invalidRequest
                }
                public static func prepare(_ row: SwiftTLA.TransitionEffectObservation) throws -> @Sendable (Receiver) -> Void {
                    try _prepare(row, isolation: nil)
                }
                public static func prepare(_ row: SwiftTLA.TransitionEffectObservation,
                                           isolation: any _Concurrency.Actor) throws -> @Sendable (Receiver) -> Void {
                    try _prepare(row, isolation: isolation)
                }
                private static func _prepare(_ row: SwiftTLA.TransitionEffectObservation,
                                             isolation: (any _Concurrency.Actor)?) throws -> @Sendable (Receiver) -> Void {
                    \(routes { member, _ in """
                        let request = if let isolation {
                            try \(family(member)).prepare(own, isolation: isolation)
                        } else {
                            try \(family(member)).prepare(own)
                        }
                        return { receiver in request(receiver.\(member.role)) }
                        """
                    })
                    throw SwiftTLA.TransitionEffectError.invalidRequest
                }
            }
            """)
        }
        let observe = effectMembers.isEmpty ? "" : """

            /// Connects the pair to the application's receivers of the unwired effects.
            ///
            /// One `send` commits the step, runs the waiting deliveries until both queues are empty,
            /// then hands the unwired requests of all those steps to the receivers, in order.
            public func connect(
                _ makeReceiver: (@escaping @Sendable (Action) async throws -> Void) -> \(requests).Receiver,
                isolation: isolated any _Concurrency.Actor = #isolation
            ) -> SwiftTLA.TransitionEffectSession<Machine, Action, \(requests)> {
                .connect(machine: self, performing: { machine, action in
                    let prepared = try SwiftTLA._nativePreparePair(machine) { next in
                        var requested: [SwiftTLA.TransitionEffectObservation] = []
                        try next._send(action) {
                            try SwiftTLA._nativeAppendContents(&requested, \(checked)._effectObservations(in: $0.snapshot))
                        }
                        return try SwiftTLA._nativeMap(requested) { try \(requests).prepare($0, isolation: isolation) }
                    }
                    return prepared.commit(to: &machine)
                }, receiving: makeReceiver, isolation: isolation)
            }
            """
        let member = checked.lowercasedFirst
        declarations += try nativeDeclarations("""
        /// The pair as the application runs it. It takes the actions of the two models only.
        public struct Machine: Sendable {
            public typealias State = \(owner).State
            public typealias Action = \(owner).Action
            public typealias Property = \(checked).Property
            public typealias ValidationScenario = \(checked).ValidationScenario

            /// The checked machine at this state. Both queues are empty.
            public private(set) var \(member): \(checked)

            private init(_ \(member): \(checked)) { self.\(member) = \(member) }

            public static func makeMachine() throws -> Machine { Machine(try \(checked).makeMachine()) }

            public var state: State { State(\(states)) }

            private static func _step(_ action: Action) throws -> \(checked).Action {
                switch action {
                \(toStep.joined(separator: "\n"))
                }
            }

            private static func _action(_ step: \(checked).Action) -> Action? {
                switch step {
                \(fromStep.joined(separator: "\n"))
                \(pair.deliverySteps.isEmpty ? "" : "default: return nil")
                }
            }

            private static var _deliveries: [\(checked).Action] { [\(deliveries.joined(separator: ", "))] }

            private var _isQuiet: \(nativeBoolType) {
                \(queues.map { "SwiftTLA._nativeIsEmpty(\(member).snapshot.\($0))" }.joined(separator: " && "))
            }

            /// Runs the waiting deliveries, the first queue first, until both queues are empty.
            private mutating func _deliver(_ observe: (\(checked)) throws -> Void) throws {
                var seen: Set<\(checked).Snapshot> = []
                while !_isQuiet {
                    // The next delivery depends on the state only, so a state seen before would repeat forever.
                    guard SwiftTLA._nativeSetInsert(&seen, \(member).snapshot) else {
                        throw SwiftTLA.PairedMachineError.deliveriesDoNotSettle
                    }
                    guard let delivery = try SwiftTLA._nativeFirst(Self._deliveries, where: { try \(member).isEnabled($0) }) else {
                        throw SwiftTLA.PairedMachineError.undeliveredMessage
                    }
                    try \(member).send(delivery)
                    try observe(\(member))
                }
            }

            private mutating func _send(_ action: Action, _ observe: (\(checked)) throws -> Void) throws {
                try \(member).send(Self._step(action))
                try observe(\(member))
                try _deliver(observe)
            }

            /// Takes one step of a model, then delivers every message it caused. Nothing changes when any part fails.
            public mutating func send(_ action: Action) throws {
                let prepared = try SwiftTLA._nativePreparePair(self) { next in
                    try next._send(action) { _ in }
                }
                prepared.commit(to: &self)
            }

            /// Whether the model can take this step now.
            public func isEnabled(_ action: Action) throws -> \(nativeBoolType) {
                guard let step = try? Self._step(action) else { return false }
                return try \(member).isEnabled(step)
            }

            /// Each step a model can take now, with the pair after that step and its deliveries.
            public func successors() throws -> [(action: Action, machine: Machine)] {
                try SwiftTLA._nativeCompactMap(\(member).successors()) { step, successor in
                    guard let action = Self._action(step) else { return nil }
                    var machine = Machine(successor)
                    try machine._deliver { _ in }
                    return (action, machine)
                }
            }

            /// Checks the pair: every order of the two models' steps and of the deliveries.
            public func checkReport(
                properties: Set<Property>, checkDeadlock: \(nativeBoolType), maximumStates: \(nativeIntType)
            ) throws -> SwiftTLA.CheckReport<\(checked)> {
                try \(member).checkReport(properties: properties, checkDeadlock: checkDeadlock, maximumStates: maximumStates)
            }
            \(observe)
        }
        """)
        return declarations
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + String(dropFirst()) }
}
