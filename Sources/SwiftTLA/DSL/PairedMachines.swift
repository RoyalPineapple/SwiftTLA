/// Wired models: the input of `PairedMachines.combined()`.
///
/// A wire says "this effect of one member arrives as this action of a member". Two shapes share this pass:
/// a pair (two models, one queue for each sender, every action also an outside input) and a system (any number of
/// models, one queue for each wire, an action with a wire into it is no outside input).
/// See Documentation/Proposals/CheckingMachinesTogether.md.
package struct PairedMachines: Sendable {
    package struct Member: Sendable {
        /// The name the composition gives this machine, for example `central`. It prefixes the machine's variables and steps.
        package let role: String
        /// The machine's parsed state, independent actions, and properties.
        package let model: TLASpec

        package init(role: String, model: TLASpec) {
            self.role = role
            self.model = model
        }
    }

    /// A member of a pair.
    package enum Sender: Sendable, Hashable {
        case first, second
    }

    /// How the members are put together.
    package enum Shape: Sendable, Hashable {
        /// Two members, one queue for each sender. The outside world may send every action, also a wired one.
        case pair
        /// Any number of members, one queue for each wire. An action with a wire into it is no input of the system.
        case system
    }

    /// What happens when the receiver cannot take the message at the front of a queue.
    package enum Unaccepted: Sendable, Hashable {
        /// The message waits, and the built-in check `NoUnacceptedMessage` reports it.
        case fail
        /// The message leaves the queue and the receiver does not change.
        case discard
        /// The message waits until the receiver takes it. Nothing reports it.
        case wait
    }

    package struct Wire: Sendable, Hashable {
        /// The position of the sending member in `members`.
        package let sender: Int
        /// The position of the receiving member in `members`.
        package let receiver: Int
        /// The effect's base name (`requestLink`) or its whole signature (`open(channel:)`).
        package let effect: String
        /// The label of the receiver's step.
        package let action: String
        package let unaccepted: Unaccepted

        /// A wire of a pair: from one member to the other.
        package init(from sender: Sender, effect: String, action: String, unaccepted: Unaccepted = .fail) {
            self.init(from: sender == .first ? 0 : 1, effect: effect, to: sender == .first ? 1 : 0, action: action,
                unaccepted: unaccepted)
        }

        package init(from sender: Int, effect: String, to receiver: Int, action: String, unaccepted: Unaccepted) {
            self.sender = sender
            self.receiver = receiver
            self.effect = effect
            self.action = action
            self.unaccepted = unaccepted
        }
    }

    package static let defaultCapacity = 2
    package static let unacceptedCheckName = "NoUnacceptedMessage"
    package static let overfillCheckName = "NoQueueOverfill"

    package let name: String
    package let shape: Shape
    package let members: [Member]
    package let wires: [Wire]
    /// The number of messages one queue holds. A step that would add more waits for a delivery.
    package let capacity: Int
    /// Properties of the composition. They name variables with `variableName(role:field:)` and the queues with `isQuiet`.
    package let invariants: [NamedStatePredicate]
    package let reachabilityProperties: [NamedStatePredicate]
    package let temporalProperties: [NamedTemporal]
    /// The implicit instances reached by helper calls in the outer rules.
    private let ruleLibraryInstances: [FormalModuleInstance]

    /// A pair of two members.
    package init(name: String, first: Member, second: Member, wires: [Wire], capacity: Int = PairedMachines.defaultCapacity,
                 invariants: [NamedStatePredicate] = [], reachabilityProperties: [NamedStatePredicate] = [],
                 temporalProperties: [NamedTemporal] = [], ruleLibraryInstances: [FormalModuleInstance] = []) {
        self.init(name: name, shape: .pair, members: [first, second], wires: wires, capacity: capacity,
            invariants: invariants, reachabilityProperties: reachabilityProperties,
            temporalProperties: temporalProperties, ruleLibraryInstances: ruleLibraryInstances)
    }

    package init(name: String, shape: Shape, members: [Member], wires: [Wire], capacity: Int = PairedMachines.defaultCapacity,
                 invariants: [NamedStatePredicate] = [], reachabilityProperties: [NamedStatePredicate] = [],
                 temporalProperties: [NamedTemporal] = [], ruleLibraryInstances: [FormalModuleInstance] = []) {
        self.name = name
        self.shape = shape
        self.members = members
        self.wires = wires
        self.capacity = capacity
        self.invariants = invariants
        self.reachabilityProperties = reachabilityProperties
        self.temporalProperties = temporalProperties
        self.ruleLibraryInstances = ruleLibraryInstances
    }

    /// The first member of a pair.
    package var first: Member { members[0] }
    /// The second member of a pair.
    package var second: Member { members[1] }

    /// The same composition with other properties of its own.
    package func with(invariants: [NamedStatePredicate], reachabilityProperties: [NamedStatePredicate],
                      temporalProperties: [NamedTemporal], ruleLibraryInstances: [FormalModuleInstance]) -> PairedMachines {
        PairedMachines(name: name, shape: shape, members: members, wires: wires, capacity: capacity, invariants: invariants,
            reachabilityProperties: reachabilityProperties, temporalProperties: temporalProperties,
            ruleLibraryInstances: ruleLibraryInstances)
    }

    // MARK: Names in the combined model

    /// The combined model's name for one state field of a member: `central` + `phase` is `centralPhase`.
    package static func variableName(role: String, field: String) -> String {
        role + field.prefix(1).uppercased() + String(field.dropFirst())
    }

    /// The combined model's name for one step of a member.
    package static func stepName(role: String, label: String) -> String {
        role + "_" + label
    }

    /// The hidden variable that holds the messages waiting between a sender of a pair and the other member.
    /// Like `$swiftTLA.effects`, this spelling cannot be a Swift binding.
    package static func queueName(from sender: String) -> String {
        "$swiftTLA.queue." + sender
    }

    /// The hidden variable that holds the messages waiting on one wire of a system.
    package static func queueName(from sender: String, effect: String) -> String {
        "$swiftTLA.queue." + sender + "." + effect
    }

    package static func deliveryStepName(from sender: String, effect: String) -> String {
        "deliver_" + sender + "_" + effect
    }

    package static func discardStepName(from sender: String, effect: String) -> String {
        "discard_" + sender + "_" + effect
    }

    /// The signature an unwired request carries in the combined model, so that a reader can tell the members apart.
    package static func unwiredSignature(role: String, signature: String) -> String {
        role + "." + signature
    }

    /// One queue of the combined model.
    package struct Queue: Sendable, Hashable {
        /// The hidden variable.
        package let name: String
        package let tlaName: String
        /// How a report names the queue: the sender's role in a pair, `role.effect` in a system.
        package let label: String
    }

    /// The queues in the order of their variables: one for each member of a pair, one for each wire of a system.
    package var queues: [Queue] {
        switch shape {
        case .pair:
            return members.map { Queue(name: Self.queueName(from: $0.role), tlaName: $0.role + "Outbox", label: $0.role) }
        case .system:
            return orderedWires.map(queue)
        }
    }

    /// The wires grouped by sender, in the order of `members`, each group in the order written.
    /// The combined model adds their steps and queues in this order.
    private var orderedWires: [Wire] {
        members.indices.flatMap { index in wires.filter { $0.sender == index } }
    }

    /// The queue that holds the messages of `wire`.
    private func queue(of wire: Wire) -> Queue {
        let sender = members[wire.sender].role
        switch shape {
        case .pair:
            return Queue(name: Self.queueName(from: sender), tlaName: sender + "Outbox", label: sender)
        case .system:
            let effect = Self.baseName(wire.effect)
            return Queue(name: Self.queueName(from: sender, effect: effect), tlaName: sender + "_" + effect + "Queue",
                label: sender + "." + effect)
        }
    }

    /// Whether the outside world may send `step` of member `member`: every step of a pair, and every step of a system
    /// that no wire delivers to.
    package func isInput(member: Int, step: String) -> Bool {
        shape == .pair || !wires.contains { $0.receiver == member && $0.action == step }
    }

    /// True when no message waits in any queue.
    package var isQuiet: StateExpr {
        let empty = queues.map { Self.isEmpty($0.name) }
        return empty.dropFirst().reduce(empty.first ?? .bool(true)) { .and($0, $1) }
    }

    package static func isQuiet(first: String, second: String) -> StateExpr {
        .and(isEmpty(queueName(from: first)), isEmpty(queueName(from: second)))
    }

    private static func isEmpty(_ queue: String) -> StateExpr {
        .equal(.tupleLength(.variable(queue)), .int(0))
    }
}

// MARK: - The combining pass

extension PairedMachines {
    /// Builds one ordinary model from the members and the wires.
    ///
    /// The result has every member's variables, every step of each member, one queue variable for each queue
    /// and one delivery step for each wire. It is a parsed model like any other: lowering adds and resets
    /// `$swiftTLA.effects`, which now holds the unwired requests only.
    ///
    /// A step of a system member that a wire delivers to is no input: its own step keeps the action's arguments, so
    /// that the generated machine can read their domains, and can never be taken.
    ///
    /// The function is pure. The same input gives the same output.
    package func combined() throws -> TLASpec {
        try validateShape()
        let sides = try self.sides()
        let variableNames = sides.flatMap { $0.variables.map(\.name) }
        if let repeated = Self.firstRepeated(variableNames) {
            throw Self.failure("variables.\(repeated)", expected: "a different combined name for each state field",
                actual: "two fields named '\(repeated)'", next: "Rename a role or a state field.")
        }
        for side in sides {
            for step in side.steps {
                if let binding = step.bindings.first(where: { variableNames.contains($0.name) }) {
                    throw Self.failure("steps.\(step.model.label.name).\(binding.name)",
                        expected: "a step argument with its own name", actual: "the name of a combined state field",
                        next: "Rename the step argument.")
                }
            }
        }

        let resolved = try resolve(orderedWires, sides: sides)
        // A member's own steps: wired requests join their queues, unwired requests keep their place.
        let routed = try sides.indices.map { index in
            let side = sides[index]
            var queueOf: [String: String] = [:]
            for wire in resolved where wire.sender == index { queueOf[wire.signature] = wire.queue.name }
            return try side.steps.map { step in
                RoutedStep(label: step.model.label.name, bindings: step.bindings,
                    statements: try Self.routing(step.model.statements, role: side.role, queues: queueOf,
                        path: "steps.\(step.model.label.name)"))
            }
        }

        // The receiver's routed step is the body of a delivery, so a reply joins the reply's queue.
        var deliverySteps: [AtomicStep] = [], deliveryFairness: [FairnessCondition] = [], unaccepted: [StateExpr] = []
        for wire in resolved {
            guard let receiver = routed[wire.receiver].first(where: { $0.label == wire.receiverStep }) else {
                throw Self.failure("wires.\(wire.effectName)", expected: "the receiver's step",
                    actual: "no step named '\(wire.receiverStep)'", next: "Report this compiler failure.")
            }
            let queue = wire.queue.name
            let front = StateExpr.tupleHead(.variable(queue))
            let isFront = StateExpr.ifThenElse(.greaterThan(.tupleLength(.variable(queue)), .int(0)),
                .equal(IssuedTransitionEffect.signature(of: front), .value(.string(wire.signature))), .bool(false))
            // The guards read the message in the queue. The body reads a copy taken before the message leaves.
            let message = StateExpr.freshBoundName("__message", avoiding: receiver.statements.algorithmScopeNames
                .union(receiver.bindings.map(\.name)).union(variableNames))
            var inQueue: [String: StateExpr] = [:], taken: [String: StateExpr] = [:]
            var conditions: [StateExpr] = []
            for (position, binding) in receiver.bindings.enumerated() {
                let kind = wire.argumentKinds[position]
                let argument = IssuedTransitionEffect.argument(position, kind: kind, of: front)
                inQueue[binding.name] = argument
                taken[binding.name] = IssuedTransitionEffect.argument(position, kind: kind, of: .variable(message))
                conditions.append(.in(argument, binding.domain))
            }
            conditions += try Self.leadingGuards(receiver.statements, path: "wires.\(wire.effectName)").map {
                StateExpr.substituteVariables(inQueue, in: $0)
            }
            let accepts = conditions.dropFirst().reduce(conditions.first ?? .bool(true)) { .and($0, $1) }
            let leave = AlgorithmStatementModel.set(target: .root(queue), value: .tupleTail(.variable(queue)))
            let body = waiting(receiver.statements).map {
                $0.substitutingVariables(taken, assignmentTargets: .preserve)
            }
            let deliver = Self.deliveryStepName(from: wire.senderRole, effect: wire.effectName)
            let arrival: [AlgorithmStatementModel] = receiver.bindings.isEmpty
                ? [leave] + body
                : [.letBinding(variable: .local(message), value: front, [leave] + body)]
            deliverySteps.append(AtomicStep(model: .init(label: .init(name: deliver),
                statements: [.when(.ifThenElse(isFront, accepts, .bool(false)))] + arrival)))
            switch wire.unaccepted {
            case .fail:
                deliveryFairness.append(.weakFairness(deliver))
                unaccepted.append(.ifThenElse(isFront, accepts, .bool(true)))
            case .wait:
                deliveryFairness.append(.weakFairness(deliver))
            case .discard:
                let discard = Self.discardStepName(from: wire.senderRole, effect: wire.effectName)
                deliverySteps.append(AtomicStep(model: .init(label: .init(name: discard), statements: [
                    .when(.ifThenElse(isFront, .not(accepts), .bool(false))), leave
                ])))
                // The front message always has one of the two steps, so the pair of them is what must happen.
                deliveryFairness.append(.weakFairnessActionGroup([deliver, discard]))
            }
        }

        var ownSteps: [AtomicStep] = []
        for (index, side) in sides.enumerated() {
            for step in routed[index] {
                // A step that only a wire delivers keeps its arguments and never runs on its own.
                let statements = isInput(member: index, step: step.label)
                    ? waiting(step.statements) : [AlgorithmStatementModel.when(.bool(false))]
                ownSteps.append(AtomicStep(model: .init(label: .init(name: Self.stepName(role: side.role, label: step.label)),
                    statements: statements), bindings: step.bindings))
            }
        }
        let steps = ownSteps + deliverySteps
        if let repeated = Self.firstRepeated(steps.map(\.model.label.name)) {
            throw Self.failure("steps.\(repeated)", expected: "a different combined name for each step",
                actual: "two steps named '\(repeated)'", next: "Rename a role, an action or an effect.")
        }

        let queues = self.queues
        var builtIn: [NamedStatePredicate] = []
        if let firstCheck = unaccepted.first {
            builtIn.append(.init(name: Self.unacceptedCheckName, body: unaccepted.dropFirst().reduce(firstCheck) { .and($0, $1) }))
        }
        let fits = queues.map { StateExpr.lessOrEqual(.tupleLength(.variable($0.name)), .int(capacity)) }
        if let firstFit = fits.first {
            builtIn.append(.init(name: Self.overfillCheckName, body: fits.dropFirst().reduce(firstFit) { .and($0, $1) }))
        }

        let invariants = sides.flatMap(\.invariants) + self.invariants + builtIn
        let reachability = sides.flatMap(\.reachabilityProperties) + reachabilityProperties
        let temporal = sides.flatMap(\.temporalProperties) + temporalProperties
        let propertyNames = invariants.map(\.name) + reachability.map(\.name) + temporal.map(\.name)
        if let repeated = Self.firstRepeated(propertyNames) {
            throw Self.failure("properties.\(repeated)", expected: "a different name for each property of the pair",
                actual: "two properties named '\(repeated)'", next: "Rename the pair's property.")
        }

        var result = TLASpec(
            name: name,
            variables: sides.flatMap(\.variables) + queues.map {
                NamedVar(name: $0.name, initialization: .expression(TransitionEffectOperand.empty), tlaName: $0.tlaName,
                    origin: .compiler)
            },
            actions: [],
            invariants: invariants,
            reachabilityProperties: reachability,
            temporalProperties: temporal,
            fairness: sides.flatMap(\.fairness) + deliveryFairness,
            checkDeadlock: members.allSatisfy(\.model.checkDeadlock),
            extendsModules: members.flatMap(\.model.extendsModules)
        )
        result.sourceAtomicSteps = steps
        result.moduleInstances = ruleLibraryInstances
        // Lowering adds `$swiftTLA.effects` and empties it at the start of each step, delivery steps included.
        result.observesTransitionEffects = true
        return result
    }

    private func validateShape() throws {
        func isIdentifier(_ text: String) -> Bool {
            guard let head = text.unicodeScalars.first, head.isASCII,
                  head.properties.isAlphabetic || head == "_" else { return false }
            return text.unicodeScalars.allSatisfy {
                $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == "_")
            }
        }
        let roles = members.map(\.role)
        guard roles.allSatisfy(isIdentifier), Set(roles).count == roles.count, shape == .system || roles.count == 2 else {
            throw Self.failure("roles", expected: "a different identifier for each machine",
                actual: roles.map { "'\($0)'" }.joined(separator: " and "), next: "Name the machines differently.")
        }
        guard capacity >= 1 else {
            throw Self.failure("capacity", expected: "a queue size of one message or more", actual: "\(capacity)",
                next: "Use a positive capacity.")
        }
        var seen: Set<[String]> = []
        for wire in wires {
            guard members.indices.contains(wire.sender), members.indices.contains(wire.receiver) else {
                throw Self.failure("wires.\(wire.effect)", expected: "a wire between two members",
                    actual: "a wire to a member that is not there", next: "Report this compiler failure.")
            }
            let sender = members[wire.sender].role
            guard seen.insert([sender, Self.baseName(wire.effect)]).inserted else {
                throw Self.failure("wires.\(wire.effect)", expected: "one wire for each effect",
                    actual: "two wires for '\(sender).\(wire.effect)'", next: "Remove one of the wires.")
            }
        }
    }

    /// Each member with its names changed to the combined names, in the order of `members`.
    private func sides() throws -> [Side] {
        try members.enumerated().map { index, member in
            let path = switch shape {
            case .pair: index == 0 ? "first" : "second"
            case .system: "members"
            }
            return try Side(member, path: path, qualifiesClaims: shape == .system)
        }
    }

    // MARK: One member, with its names changed to the combined names

    private struct Side {
        let role: String
        let variables: [NamedVar]
        /// The steps keep their own labels here. The combined labels are given last.
        let steps: [AtomicStep]
        let invariants: [NamedStatePredicate]
        let reachabilityProperties: [NamedStatePredicate]
        let temporalProperties: [NamedTemporal]
        let fairness: [FairnessCondition]

        init(_ member: Member, path: String, qualifiesClaims: Bool) throws {
            let model = member.model
            if let diagnostic = model.diagnostics.first { throw diagnostic }
            let unsupported: [(String, Bool)] = [
                ("a process", !model.sourceAlgorithms.isEmpty), ("a formal action", !model.actions.isEmpty),
                ("a Configuration", !model.parameters.isEmpty), ("a constant", !model.constants.isEmpty),
                ("a formal parameter", !model.formalParameters.isEmpty),
                ("a checking register", !model.checkingRegisters.isEmpty),
                ("an Expect declaration", !model.publicActionDeclarations.isEmpty),
                ("a state view", !model.stateViews.isEmpty), ("a Validation", !model.validationScenarios.isEmpty),
                ("a postcondition", !model.namedPostconditions.isEmpty),
                ("a fairness profile", !model.fairnessProfiles.isEmpty),
                ("an initial-state selection", !model.initialInvariantSelections.isEmpty),
                ("an assumption", !model.assumptions.isEmpty), ("a state constraint", !model.constraints.isEmpty),
                ("an action constraint", !model.actionConstraints.isEmpty),
                ("a recursive function", !model.recursiveFuncs.isEmpty),
                ("a formal operator", !model.formalOperatorDefinitions.isEmpty),
                ("an imported module", !model.imports.isEmpty || !model.importConfigurations.isEmpty),
                ("a module instance", !model.moduleInstances.isEmpty || !model.generatedModelInstances.isEmpty),
                ("a refinement", !model.refinements.isEmpty || !model.generatedRefinements.isEmpty),
                ("a symmetry set", !model.symmetrySets.isEmpty)
            ]
            if let found = unsupported.first(where: { $0.1 }) {
                throw PairedMachines.failure("\(path).\(member.role)",
                    expected: "a model with state, independent actions, and properties", actual: found.0,
                    next: "Remove the declaration, or check this machine alone.")
            }
            role = member.role
            let names = Dictionary(model.variables.map { ($0.name, PairedMachines.variableName(role: member.role, field: $0.name)) },
                uniquingKeysWith: { first, _ in first })
            let replacements = names.mapValues { StateExpr.variable($0) }
            func expression(_ value: StateExpr) -> StateExpr { StateExpr.substituteVariables(replacements, in: value) }
            variables = model.variables.map { variable in
                let initialization: VariableInitialization
                switch variable.initialization {
                case .value, .closed: initialization = variable.initialization
                case .expression(let value): initialization = .expression(expression(value))
                case .memberOf(let domain): initialization = .memberOf(expression(domain))
                }
                return NamedVar(name: names[variable.name] ?? variable.name, initialization: initialization,
                    tlaName: variable.tlaName.map { member.role + "_" + $0 },
                    displayLabel: member.role + "." + (variable.displayLabel ?? variable.name),
                    generatedSwiftType: variable.generatedSwiftType, resolvedValueType: variable.resolvedValueType,
                    authoredSwiftType: variable.authoredSwiftType, origin: variable.origin, isControl: variable.isControl)
            }
            steps = model.sourceAtomicSteps.map { step in
                AtomicStep(model: .init(label: step.model.label, statements: step.model.statements.map {
                    $0.substitutingVariables(replacements, assignmentTargets: .replaceWhenVariable)
                }), bindings: step.bindings.map {
                    ActionBinding(name: $0.name, domain: expression($0.domain), generatedSwiftType: $0.generatedSwiftType)
                })
            }
            // A member's claim keeps its own name under the member's role. A system reports it as `role.name`.
            func reference(_ value: PropertyReference?, name: String) -> PropertyReference? {
                guard qualifiesClaims else { return value }
                return PropertyReference(name: PairedMachines.stepName(role: member.role, label: name),
                    displayLabel: member.role + "." + (value?.displayLabel ?? name))
            }
            func property(_ value: NamedStatePredicate) -> NamedStatePredicate {
                .init(name: PairedMachines.stepName(role: member.role, label: value.name), body: expression(value.body),
                    reference: reference(value.reference, name: value.name))
            }
            invariants = model.invariants.map(property)
            reachabilityProperties = model.reachabilityProperties.map(property)
            temporalProperties = model.temporalProperties.map { value in
                let substituted = value.substitutingVariables(replacements)
                return NamedTemporal(name: PairedMachines.stepName(role: member.role, label: value.name),
                    expr: substituted.expr, bindings: substituted.bindings, reference: reference(value.reference, name: value.name))
            }
            func step(_ label: String) -> String { PairedMachines.stepName(role: member.role, label: label) }
            func condition(_ value: FairnessCondition) -> FairnessCondition {
                switch value {
                case .projected(let inner, let projection): .projected(condition(inner), expression(projection))
                case .weakFairness(let name): .weakFairness(step(name))
                case .strongFairness(let name): .strongFairness(step(name))
                case .weakFairnessNext, .strongFairnessNext: value
                case .weakFairnessNextPreserving(let preserved): .weakFairnessNextPreserving(expression(preserved))
                case .weakFairnessActionCall(let call): .weakFairnessActionCall(.init(name: step(call.name), arguments: call.arguments))
                case .strongFairnessActionCall(let call): .strongFairnessActionCall(.init(name: step(call.name), arguments: call.arguments))
                case .weakFairnessEachAction(let name): .weakFairnessEachAction(step(name))
                case .strongFairnessEachAction(let name): .strongFairnessEachAction(step(name))
                case .weakFairnessActionGroup(let names): .weakFairnessActionGroup(names.map(step))
                case .strongFairnessActionGroup(let names): .strongFairnessActionGroup(names.map(step))
                case .weakFairnessEachActionGroup(let names): .weakFairnessEachActionGroup(names.map(step))
                case .strongFairnessEachActionGroup(let names): .strongFairnessEachActionGroup(names.map(step))
                }
            }
            // Fairness on "any step" of one member would become fairness on any step of the pair.
            if model.fairness.contains(where: {
                switch $0 {
                case .weakFairnessNext, .strongFairnessNext, .weakFairnessNextPreserving: true
                default: false
                }
            }) {
                throw PairedMachines.failure("\(path).\(member.role).fairness", expected: "fairness on named steps",
                    actual: "fairness on every step of the model", next: "Declare fairness for each step by name.")
            }
            fairness = model.fairness.map(condition)
        }
    }

    // MARK: Wires

    /// One step of a member after its requests were routed, before it waits on its queues.
    private struct RoutedStep {
        let label: String
        let bindings: [ActionBinding]
        let statements: [AlgorithmStatementModel]
    }

    private struct ResolvedWire {
        let sender: Int
        let receiver: Int
        let senderRole: String
        /// The effect's base name. It is unique among one sender's wires.
        let effectName: String
        let signature: String
        let argumentKinds: [TransitionEffectArgumentKind]
        /// The receiver's own label for the step.
        let receiverStep: String
        let unaccepted: Unaccepted
        let queue: Queue
    }

    private static func baseName(_ effect: String) -> String {
        String(effect.prefix { $0 != "(" })
    }

    private func resolve(_ wires: [Wire], sides: [Side]) throws -> [ResolvedWire] {
        // The requests each member issues, by signature, with their argument types, in the order first issued.
        var issued: [[String: [TransitionEffectArgumentKind]]] = []
        var orders: [[String]] = []
        for side in sides {
            var kinds: [String: [TransitionEffectArgumentKind]] = [:]
            var order: [String] = []
            for step in side.steps {
                try Self.visit(step.model.statements) { statement in
                    guard let request = IssuedTransitionEffect(statement) else { return }
                    if let known = kinds[request.signature] {
                        guard known == request.argumentKinds else {
                            throw Self.failure("\(side.role).effects.\(request.signature)",
                                expected: "the same argument types at each call", actual: "different argument types",
                                next: "Give each call of the effect the declared argument types.")
                        }
                    } else {
                        kinds[request.signature] = request.argumentKinds
                        order.append(request.signature)
                    }
                }
            }
            issued.append(kinds)
            orders.append(order)
        }
        return try wires.map { wire in
            let sender = sides[wire.sender], receiver = sides[wire.receiver], order = orders[wire.sender]
            let path = "wires.\(sender.role).\(wire.effect)"
            let matches = order.filter { wire.effect.contains("(") ? $0 == wire.effect : Self.baseName($0) == wire.effect }
            guard let signature = matches.first else {
                throw Self.failure(path, code: .unknownReference, expected: "an effect that a step of '\(sender.role)' issues",
                    actual: "no step issues '\(wire.effect)'; issued effects: \(order.sorted())",
                    next: "Name an effect of '\(sender.role)', or issue it in a step.")
            }
            guard matches.count == 1 else {
                throw Self.failure(path, code: .unknownReference, expected: "one effect named '\(wire.effect)'",
                    actual: "\(matches.sorted())", next: "Give the effects different base names.")
            }
            guard let step = receiver.steps.first(where: { $0.model.label.name == wire.action }) else {
                throw Self.failure(path, code: .unknownReference, expected: "an independent action of '\(receiver.role)'",
                    actual: "no independent action named '\(wire.action)'; actions: \(receiver.steps.map(\.model.label.name).sorted())",
                    next: "Name an independent action of '\(receiver.role)'.")
            }
            let kinds = issued[wire.sender][signature] ?? []
            let expected = step.bindings.map { Self.payloadKind($0.generatedSwiftType) }
            guard expected.count == kinds.count, zip(expected, kinds).allSatisfy({ $0 == $1 }) else {
                throw Self.failure(path, expected: "the payload of '\(receiver.role).\(wire.action)': ("
                        + step.bindings.map { $0.generatedSwiftType ?? "unresolved" }.joined(separator: ", ") + ")",
                    actual: "the arguments of '\(signature)': (" + kinds.map(\.swiftType).joined(separator: ", ") + ")",
                    next: "Wire an effect to an action with the same Int, String or Bool arguments in the same order.")
            }
            return ResolvedWire(sender: wire.sender, receiver: wire.receiver, senderRole: sender.role,
                effectName: Self.baseName(signature), signature: signature, argumentKinds: kinds,
                receiverStep: wire.action, unaccepted: wire.unaccepted, queue: queue(of: wire))
        }
    }

    /// Throws the first problem of the wire at `index` alone: its effect, its action, their payloads, and the
    /// receiver's guards. A source reader asks it to report the problem at the wire.
    package func checkWire(at index: Int) throws {
        try validateShape()
        let sides = try self.sides()
        guard let wire = try resolve([wires[index]], sides: sides).first,
              let step = sides[wire.receiver].steps.first(where: { $0.model.label.name == wire.receiverStep }) else { return }
        _ = try Self.leadingGuards(step.model.statements, path: "wires.\(wire.effectName)")
    }

    /// One wire as the combined model routes it. A generated machine reads it to run the receiver's own method
    /// for a delivery, so that the routing has one owner: this pass.
    package struct Route: Sendable {
        /// The position of the sending member in `members`.
        package let senderIndex: Int
        /// The position of the receiving member in `members`.
        package let receiverIndex: Int
        /// The signature that the message carries in its queue.
        package let signature: String
        /// The receiver's own label for the step that takes the message.
        package let receiverStep: String
        package let deliveryStep: String
        /// Nil when an unaccepted message waits or is a failure that `NoUnacceptedMessage` reports.
        package let discardStep: String?
        /// The queue that holds the message.
        package let queue: Queue

        /// The sending member of a pair.
        package var sender: Sender { senderIndex == 0 ? .first : .second }
    }

    /// The wires in the order `combined()` adds their steps: grouped by sender, in the order of `members`.
    package func routes() throws -> [Route] {
        try validateShape()
        return try resolve(orderedWires, sides: try sides()).map { wire in
            Route(senderIndex: wire.sender, receiverIndex: wire.receiver, signature: wire.signature,
                receiverStep: wire.receiverStep,
                deliveryStep: Self.deliveryStepName(from: wire.senderRole, effect: wire.effectName),
                discardStep: wire.unaccepted == .discard
                    ? Self.discardStepName(from: wire.senderRole, effect: wire.effectName) : nil,
                queue: wire.queue)
        }
    }

    package static func isDeliveryPayloadType(_ swiftType: String?) -> Bool {
        payloadKind(swiftType) != nil
    }

    private static func payloadKind(_ swiftType: String?) -> TransitionEffectArgumentKind? {
        switch swiftType {
        case "Int", "Swift.Int": .integer
        case "String", "Swift.String": .string
        case "Bool", "Swift.Bool": .boolean
        default: nil
        }
    }

    // MARK: Statements

    /// Calls `body` with each statement of `statements` and of the statements nested in them.
    package static func visit(_ statements: [AlgorithmStatementModel],
                              _ body: (AlgorithmStatementModel) throws -> Void) rethrows {
        for statement in statements {
            try body(statement)
            switch statement {
            case .letBinding(_, _, let nested), .with(_, _, let nested), .choose(_, _, let nested):
                try visit(nested, body)
            case .ifElse(_, let first, let second), .either(let first, let second):
                try visit(first, body)
                try visit(second, body)
            case .rejected, .when, .assert, .set, .parallel, .goto, .call, .return, .stop, .skip:
                break
            }
        }
    }

    /// Sends each wired request to its queue, `queues[signature]`, and marks each unwired request with the member's role.
    private static func routing(_ statements: [AlgorithmStatementModel], role: String, queues: [String: String],
                                path: String) throws -> [AlgorithmStatementModel] {
        func nested(_ body: [AlgorithmStatementModel]) throws -> [AlgorithmStatementModel] {
            try routing(body, role: role, queues: queues, path: path)
        }
        return try statements.map { statement in
            switch statement {
            case .letBinding(let definition, let value, let body):
                return try .letBinding(variable: definition, value: value, nested(body))
            case .with(let variable, let source, let body):
                return try .with(variable: variable, source: source, nested(body))
            case .choose(let variable, let domain, let body):
                return try .choose(variable: variable, domain: domain, nested(body))
            case .ifElse(let condition, let first, let second):
                return try .ifElse(condition, nested(first), nested(second))
            case .either(let first, let second):
                return try .either(nested(first), nested(second))
            case .set(let target, _):
                if let request = IssuedTransitionEffect(statement) {
                    if let queue = queues[request.signature] {
                        return request.append(to: queue)
                    }
                    return request.append(to: TransitionEffectOperand.root,
                        signature: unwiredSignature(role: role, signature: request.signature))
                }
                guard target.root != TransitionEffectOperand.root else {
                    throw failure(path, expected: "requests issued through the effects argument",
                        actual: "another write of the requested effects", next: "Report this compiler failure.")
                }
                return statement
            case .parallel(let assignments):
                guard !assignments.contains(where: { $0.target.root == TransitionEffectOperand.root }) else {
                    throw failure(path, expected: "requests issued through the effects argument",
                        actual: "another write of the requested effects", next: "Report this compiler failure.")
                }
                return statement
            case .rejected, .when, .assert, .goto, .call, .return, .stop, .skip:
                return statement
            }
        }
    }

    /// A step that adds to a queue waits until its messages fit, once for each queue it adds to. A step that starts
    /// from an empty queue always runs, so that `NoQueueOverfill` can report a step that issues more than the queue holds.
    private func waiting(_ statements: [AlgorithmStatementModel]) -> [AlgorithmStatementModel] {
        var result = statements
        var avoided = statements.algorithmScopeNames
        for queue in queues.map(\.name) {
            var adds = false
            Self.visit(statements) { statement in
                if case .set(let target, _) = statement, target.root == queue { adds = true }
            }
            guard adds else { continue }
            let length = StateExpr.tupleLength(.variable(queue))
            let start = StateExpr.freshBoundName("__queueStart", avoiding: avoided)
            avoided.insert(start)
            result = [.letBinding(variable: .local(start), value: length, result + [
                .when(.or(.equal(.variable(start), .int(0)), .lessOrEqual(length, .int(capacity))), observesQueueCapacity: true)
            ])]
        }
        return result
    }

    /// The guards a receiver's step starts with.
    /// They are the step's whole condition only if nothing after them can wait, so any other shape is refused.
    private static func leadingGuards(_ statements: [AlgorithmStatementModel], path: String) throws -> [StateExpr] {
        var guards: [StateExpr] = []
        for statement in statements {
            guard case .when(let condition, _, _) = statement else { break }
            guards.append(condition)
        }
        var waits = false
        visit(Array(statements.dropFirst(guards.count))) { statement in
            switch statement {
            case .when, .with, .choose, .either, .rejected, .goto, .call, .return, .stop: waits = true
            case .assert, .set, .parallel, .letBinding, .ifElse, .skip: break
            }
        }
        guard !waits else {
            throw failure(path, expected: "a wired action whose enabling conditions are all in leading `require(...)` statements",
                actual: "a receiver body that may wait, choose nondeterministically, or transfer control after its leading requirements",
                next: "Start the receiver action with its `require(...)` statements and keep the remaining body deterministic.")
        }
        return guards
    }

    // MARK: Diagnostics

    private static func firstRepeated(_ names: [String]) -> String? {
        var seen: Set<String> = []
        return names.first { !seen.insert($0).inserted }
    }

    private static func failure(_ path: String, code: CompilationDiagnostic.Code = .invalidAlgorithm,
                                expected: String, actual: String, next: String) -> CompilationDiagnostic {
        CompilationDiagnostic(code: code, stage: .validation, path: "pair." + path, expected: expected, actual: actual,
            nextSafeAction: next)
    }
}
