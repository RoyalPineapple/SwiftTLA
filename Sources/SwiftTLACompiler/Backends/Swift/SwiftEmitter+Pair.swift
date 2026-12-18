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
        try pair.queues.map { outgoing in
            guard case .array(let row)? = program.variableTypes[outgoing.id] else {
                throw unsupported("queue \(outgoing.label)")
            }
            let queue = variable(outgoing.id)
            let name = fieldRead("item", type: row, index: 0)
            let sent = String(reflecting: " · \(outgoing.label) sent ")
            return " + (snapshot.\(queue).isEmpty ? \"\" : \(sent) + "
                + "snapshot.\(queue).map { item in \(name) }.joined(separator: \", \"))"
        }.joined()
    }

    /// The model of the pair whose own `@Action` method `action` is, and its step. Nil for a delivery or a discard.
    func pairedStep(of action: ActionID) -> (member: PairedModelSurface.Member, step: PairedModelSurface.Step)? {
        let name = program[action].declaration.name
        for member in model.pair?.members ?? [] {
            if let step = member.steps.first(where: { $0.step == name }) { return (member, step) }
        }
        return nil
    }

    /// The combined model's action named `name`.
    func pairedAction(named name: String) -> ActionID? {
        program.behavior.actions.first { $0.declaration.name == name }?.id
    }

    /// The wire whose front message `action` delivers or, when `discards`, drops. Nil for a model's own step.
    func pairedDelivery(of action: ActionID) -> (delivery: PairedModelSurface.Delivery, discards: Bool)? {
        let name = program[action].declaration.name
        for delivery in model.pair?.deliveries ?? [] {
            if delivery.deliveryStep == name { return (delivery, false) }
            if delivery.discardStep == name { return (delivery, true) }
        }
        return nil
    }

    /// The pair's requests: each row is a signature and the arguments' lanes, as `Argument._lanes` writes them.
    private func pairedRequestLayout() throws -> (id: VariableID, requests: CompiledValueType, row: CompiledValueType,
                                                  lanes: CompiledValueType) {
        guard let effects = program.layout.variables.first(where: { $0.declaration.name == TransitionEffectOperand.root }),
              let requests = program.variableTypes[effects.id], case .array(let row) = requests,
              case .tuple(let rowFields) = row, rowFields.count == 2, case .array(let lanes) = rowFields[1] else {
            throw unsupported("invalid transition effect observation layout of a pair")
        }
        return (effects.id, requests, row, lanes)
    }

    /// `_model`: the author's struct of `member`, built with its loading initializer from the member's fields in the state.
    private func pairedModelLoad(_ member: PairedModelSurface.Member) throws -> String {
        guard let authored = member.authored else { throw unsupported("a model of a pair without its own struct") }
        let own = Dictionary(uniqueKeysWithValues: member.fields.map { ($0.name, $0.variable) })
        // The member's own State, field by field, in the order its initializer takes them.
        let fields = try authored.state.map { name -> String in
            guard let variable = own[name], let field = model.api.variables.first(where: {
                program.layout.variables[$0.id.ordinal].declaration.name == variable
            }) else { throw unsupported("field '\(name)' of '\(member.typeName)' outside the pair's State") }
            return "\(name): state.state.\(field.swiftIdentifier)"
        }
        let state = "\(member.typeName).\(member.stateType)(\(fields.joined(separator: ", ")))"
        return "let _model = " + authoredLoad(member.typeName, arguments: ["_swiftTLALoading: " + state],
            defaultsChoose: authored.defaultsChoose)
    }

    /// The successor's fields outside State. `values` holds those the step changes: a queue it takes from or adds to,
    /// and its requests. Every other queue stays as it is.
    private func pairedHiddenFields(_ values: [VariableID: String]) throws -> String {
        try program.layout.variables.filter { stateMemberNames[$0.id] == nil }.map { field in
            if let value = values[field.id] { return ", \(variable(field.id)): \(value)" }
            guard model.pair?.queues.contains(where: { $0.id == field.id }) == true else {
                throw unsupported("state outside State in a pair that runs its models' methods")
            }
            return ", \(variable(field.id)): state.\(variable(field.id))"
        }.joined()
    }

    /// One step of one model of the pair, as one call of `call` on that model's own struct, built from its fields.
    ///
    /// The other model and the other queue stay as they are, except as `kept` says: a delivery takes its message
    /// from the other queue. `entry` runs first and may end the step. The combined model routes the requests of the
    /// step: a wired request joins this model's queue, every other one stays in the step's requests, marked with the
    /// role. A step that can add to its queue waits while the queue, not empty before the step, would hold more than
    /// its capacity: the combining pass puts that condition on exactly the steps whose body adds to the queue.
    func pairedAuthoredStepBody(_ action: CompiledAction, member: PairedModelSurface.Member, call: String,
                                entry: String = "", kept: [VariableID: String] = [:]) throws -> String {
        guard let pair = model.pair else { throw unsupported("a pair step outside a pair") }
        let layout = try pairedRequestLayout()
        let own = Dictionary(uniqueKeysWithValues: member.fields.map { ($0.variable, $0.name) })
        let fields = model.api.variables.map { field in
            field.argumentLabel + ": " + (own[program.layout.variables[field.id.ordinal].declaration.name].map {
                "_next.`\($0)`"
            } ?? "state.state.\(field.swiftIdentifier)")
        }.joined(separator: ", ")
        let waits = action.body.waitsOnQueueCapacity
        // The queues a wire fills from this model. Each starts from the state, or from what `kept` says: a delivery
        // has taken its message from it.
        let routed = member.hasEffects ? member.outgoing.filter { !$0.signatures.isEmpty } : []
        guard !waits || !routed.isEmpty else {
            throw unsupported("a pair step that waits on a queue it cannot add to")
        }
        let starts = routed.map { kept[$0.id] ?? "state." + variable($0.id) }
        var routing = "", rows = "[]"
        var changed = kept
        if member.hasEffects {
            // The same rows as the machine stores requests. The text of a field argument says whether building it can throw.
            let lanes = ["lanes.tag", "lanes.integer", "SwiftTLA._authoredEffectText(lanes.string)", "lanes.boolean"]
            let argument = lanes.indices.map { fieldArgument(lanes[$0], type: layout.lanes, index: $0) }.joined(separator: ", ")
            func request(_ signature: String) throws -> String {
                let fields = fieldArgument("SwiftTLA._authoredEffectText(\(signature))", type: layout.row, index: 0) + ", "
                    + fieldArgument("_arguments", type: layout.row, index: 1)
                return (fields.contains("try ") ? "try " : "") + "\(try swiftType(layout.row))(\(fields))"
            }
            let marked = "_rows.append(\(try request(String(reflecting: member.role + ".") + " + item.signature")))"
            let cases = try routed.enumerated().map { index, queue in
                """
                case \(queue.signatures.map { String(reflecting: $0) }.joined(separator: ", ")):
                    _queue\(index).append(\(try request("item.signature")))
                """
            }
            let route = cases.isEmpty ? marked : """
            switch item.signature {
            \(cases.joined(separator: "\n"))
            default:
                \(marked)
            }
            """
            routing = """
            \(starts.enumerated().map { "var _queue\($0.offset) = \($0.element)" }.joined(separator: "\n"))
            var _rows: \(try swiftType(layout.requests)) = []
            for item in _effects {
                let _arguments = \(argument.contains("try ") ? "try " : "")item.arguments.map { argument in
                    let lanes = argument._lanes
                    return \(try swiftType(layout.lanes))(\(argument))
                }
                \(route)
            }
            """
            rows = "_rows"
            for (index, queue) in routed.enumerated() { changed[queue.id] = "_queue\(index)" }
        }
        let fits = starts.enumerated().map { "SwiftTLA._nativeIsEmpty(\($0.element)) || _queue\($0.offset).count <= \(pair.capacity)" }
        let capacity = !waits ? "" : """
            guard \(fits.map { "(\($0))" }.joined(separator: ", ")) else {
                context?._recordQueueCapacityRejection()
                return
            }
            """
        changed[layout.id] = rows
        let hidden = try pairedHiddenFields(changed)
        let visitor = member.hasEffects ? ", effects: { _next, _effects in" : ") { _next in"
        return """
        \(entry)
        \(try pairedModelLoad(member))
        var emitted = SwiftTLA._nativeCandidateSet(Snapshot.self)
        var yields = SwiftTLA._nativeBranchYieldBuffer(context)
        defer { SwiftTLA._nativePublishBranchYields(&context, yields) }
        try SwiftTLA._forEachAuthoredSuccessor(of: _model, { \(call) }\(visitor)
            \(routing)
            \(capacity)
            let candidate = Snapshot(state: State(\(fields))\(hidden))
            let retained = SwiftTLA._nativeInsertCandidate(&emitted, candidate)
            SwiftTLA._nativeAppendBranchYield(&yields, arm: nil, retained: retained)
            if retained { try visit(candidate) }
        }\(member.hasEffects ? ")" : "")
        return []
        """
    }

    /// A delivery or a discard of the message at the front of the sender's queue, through the receiver's own method.
    ///
    /// The message carries its arguments in lanes; each argument is read back from the lane of its type, the inverse
    /// of `Argument._lanes`. The receiver accepts the message when each argument is in its parameter's domain and
    /// its method completes for some choice. That is the condition the formal model writes, the domains and the
    /// receiver's leading `require`s, because the combining pass refuses a receiver that can refuse anywhere else.
    /// A delivery takes the message and runs the method, and its requests are routed as in the receiver's own step.
    /// A discard takes the message from a receiver that does not accept it, and changes nothing else.
    mutating func pairedDeliveryBody(_ action: CompiledAction, delivery: PairedModelSurface.Delivery, discards: Bool,
                                     method: String, labels: [String?]) throws -> String {
        let layout = try pairedRequestLayout()
        guard let target = pairedAction(named: delivery.receiverStep), let receiver = pairedStep(of: target)?.member,
              program[target].bindings.count == labels.count else {
            throw unsupported("the receiver of pair step \(action.declaration.name)")
        }
        let queue = "state." + variable(delivery.queue)
        let message = "_message." + fieldName(layout.row, index: 0)
        var lines = [
            "guard let _message = \(queue).first, \(message) == \(String(reflecting: delivery.signature)) else { return [] }",
            "let _rest = try SwiftTLA._nativeSequenceTail(\(queue))"
        ]
        var arguments: [String] = [], tests: [String] = [], substitutions: [BinderID: String] = [:]
        for (index, (label, binding)) in zip(labels, program[target].bindings).enumerated() {
            // The lane in which a request keeps a value of the argument's type.
            let lane: Int
            let type = program.bindingTypes[binding.binder] ?? .unknown
            switch type {
            case .int: lane = 1
            case .string: lane = 2
            case .bool: lane = 3
            default: throw unsupported("argument \(index) of pair step \(action.declaration.name)")
            }
            let name = "_argument\(index)"
            lines.append("let \(name) = _message.\(fieldName(layout.row, index: 1))[\(index)].\(fieldName(layout.lanes, index: lane))")
            // A later domain may read an earlier argument, as the formal model's domains read its arguments.
            substitutions[binding.binder] = name
            if let plan = argumentMembership(of: binding) {
                tests.append(try membershipSource(plan, candidate: name, type: type, state: "state.", substitutions: substitutions))
            } else {
                let test = IRExpr(operation: .in, resultType: .bool, children: [
                    IRExpr(operation: .boundValue(binding.binder), resultType: type, children: []), binding.domain
                ])
                tests.append(try expression(test, state: "state.", substitutions: substitutions))
            }
            arguments.append(label.map { "\($0): \(name)" } ?? name)
        }
        let call = "try SwiftTLA._authoredStep($0.`\(method)`(\(arguments.joined(separator: ", "))))"
        let condition = tests.joined(separator: ", ")
        guard discards else {
            lines += tests.isEmpty ? [] : ["guard \(condition) else { return [] }"]
            return try pairedAuthoredStepBody(action, member: receiver, call: call, entry: lines.joined(separator: "\n"),
                kept: [delivery.queue: "_rest"])
        }
        // The runs only ask whether the method completes; the receiver's state stays as it is.
        let refused = try pairedModelLoad(receiver)
            + "\nguard try !SwiftTLA._authoredRunCompletes(of: _model, { \(call) }) else { return [] }"
        lines.append(tests.isEmpty ? refused : "if \(condition) {\n\(refused)\n}")
        return """
        \(lines.joined(separator: "\n"))
        defer { SwiftTLA._nativePublishSingleBranchYield(&context, arm: nil) }
        try visit(Snapshot(state: state.state\(try pairedHiddenFields([delivery.queue: "_rest", layout.id: "[]"]))))
        return []
        """
    }

    func pairedMembers(_ pair: PairedModelSurface) throws -> [DeclSyntax] {
        let checked = PairedModelSurface.interleavingName
        // A system is checked, not run: it has no application machine yet, so no `send` that drains its queues.
        if pair.isSystem {
            return try nativeDeclarations("""
            /// How a system is checked: every order of its inputs and of the deliveries on its wires.
            /// The checked machine is `\(checked)`. A system has no application machine yet.
            public enum Machine {
                public typealias Property = \(checked).Property
                public typealias ValidationScenario = \(checked).ValidationScenario
            }
            """)
        }
        let owner = model.typeName
        let requests = PairedModelSurface.requestsName
        let actions = Dictionary(uniqueKeysWithValues: model.api.actions.map { action in
            (program[action.compiledAction].declaration.name, action)
        })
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
                member.role == pair.members[0].role ? "_PairFirstEffectFamily" : "_PairSecondEffectFamily"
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
            /// One `send` runs the step and waiting deliveries until both queues are empty. It commits
            /// the pair, then hands the unwired requests of all those steps to the receivers, in order.
            public func connect(
                _ makeReceiver: (@escaping @Sendable (Action) async throws -> Void) -> \(requests).Receiver,
                isolation: isolated any _Concurrency.Actor = #isolation
            ) -> SwiftTLA.TransitionEffectSession<Machine, Action, \(requests)> {
                ._connectGenerated(machine: self, observing: { candidate, action in
                    var requested: [SwiftTLA.TransitionEffectObservation] = []
                    try candidate._send(action) {
                        try SwiftTLA._nativeAppendContents(&requested, \(checked)._effectObservations(in: $0.snapshot))
                    }
                    return requested
                }, receiving: makeReceiver, isolation: isolation)
            }
            """
        let member = checked.lowercasedFirst
        let quiet = pair.queues.map {
            "SwiftTLA._nativeIsEmpty(\(member).snapshot.\(variable($0.id)))"
        }.joined(separator: " && ")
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
                \(quiet)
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

private extension IRAction {
    /// The step waits while its queue would hold more than the pair's capacity.
    var waitsOnQueueCapacity: Bool {
        var pending = [self]
        while let node = pending.popLast() {
            switch node {
            case .guard_(let value) where value.guardObservation == .queueCapacity: return true
            case .assign, .unchanged, .guard_: break
            case .existsAction(_, _, let body), .define(_, _, let body): pending.append(body)
            case .ifElse(_, let first, let second), .and(let first, let second), .or(let first, let second):
                pending.append(first)
                pending.append(second)
            }
        }
        return false
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + String(dropFirst()) }
}
