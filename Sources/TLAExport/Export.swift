import SwiftTLACheckedModel
import SwiftTLACompilerStack
import SwiftTLAIntegerEncoding
import SwiftTLAFormalStrings

/// A model as a TLA+ module and the configuration that tells TLC what to check.
public struct ExportedModule: Sendable, Equatable {
    public let tla: String
    package let checks: ExportedConfiguration
    package let identifiers: ExportedNames
    /// The module each INSTANCE declaration needs, indexed by the instance operator.
    package let imports: [TLAName: ExportedModule]
    public var configuration: String { checks.configuration }
    /// TLC stops at its first counterexample. Search for each witness separately.
    public var reachability: [String: String] { checks.reachability }
    /// The Swift name behind each TLA+ variable and action, as JSON: what a tool comparing
    /// TLC's states with the Swift checker's reads, so that names are decided here only.
    public var names: String { identifiers.json }
    /// The empty results module when an action runs untranslated Swift (`UntranslatedResults`); `#check` fills it in.
    public var results: String?
    /// The TLA+ names of the actions whose writes come from the results module.
    public var untranslatedActions: [String] = []
    /// The Swift names of those actions' methods.
    public var untranslatedMethods: [String] = []
    /// Whether the module declares the model value `None`, which a module that instantiates it
    /// must then declare too.
    let declaresNone: Bool
}

extension Model {
    /// Writes the model as TLA+. Every model the gate accepts can be written; a thrown
    /// `ExportDefect` is a defect in this package.
    public func exported() throws(ExportDefect) -> ExportedModule {
        try exported(linked: nil)
    }

    package func exported(linked: LinkedEncoding?) throws(ExportDefect) -> ExportedModule {
        try structuredExport(linked: linked).module
    }

    /// Keep the writer's tree for consumers that inspect formal definitions before serialization.
    package func structuredExport(linked: LinkedEncoding? = nil) throws(ExportDefect) -> (tree: TLAModule, module: ExportedModule) {
        try write(forComparison: false, linked: linked?.model == self ? linked : nil)
    }

    /// The comparison asks separately about invalid starts and every valid successor.
    package func exportedForComparison(
        freezing selection: FreezeSelection? = nil, temporalBindings: [Int: [[Expr]]] = [:], keyClasses: [[String]] = []
    ) throws(ExportDefect) -> ExportedModule {
        try write(forComparison: true, freezing: selection, temporalBindings: temporalBindings, keyClasses: keyClasses).module
    }

    private func write(
        forComparison: Bool, linked: LinkedEncoding? = nil, freezing selection: FreezeSelection? = nil, temporalBindings: [Int: [[Expr]]] = [:], keyClasses: [[String]] = []
    ) throws(ExportDefect) -> (tree: TLAModule, module: ExportedModule) {
        let result: Result<(TLAModule, ExportedModule), ExportDefect> = CompilerStack.run {
            do throws(ExportDefect) {
                return .success(try exported(forComparison: forComparison, linked: linked, freezing: selection,
                    temporalBindings: temporalBindings, keyClasses: keyClasses))
            } catch { return .failure(error) }
        }
        return try result.get()
    }

    private func exported(
        forComparison: Bool, linked: LinkedEncoding? = nil, inheritedWords: Bool = false, freezing selection: FreezeSelection? = nil,
        temporalBindings: [Int: [[Expr]]] = [:], keyClasses: [[String]] = []
    ) throws(ExportDefect) -> (tree: TLAModule, module: ExportedModule) {
        let names = try Names(self)
        let translate = try Translator(self, names, reportingFailures: forComparison, inheritedWords: inheritedWords, linked: linked)
        let sequencer = Sequencer(translate: translate)
        var declarations: [TLADeclaration] = []

        let parameters = names.keys + names.settings + names.pools
        if !parameters.isEmpty { declarations.append(.constants(parameters)) }
        if !names.modelValues.isEmpty { declarations.append(.constants(names.modelValues)) }
        let replies = names.actions.compactMap { names.replyWitnesses[$0] }
        let stateFields = names.fields + replies
        if !stateFields.isEmpty { declarations.append(.variables(stateFields)) }
        let preludeAt = declarations.count
        // A process waiting with no possible turn is stuck. An action can wait for a caller.
        var checks = ExportedConfiguration(names, checksDeadlock: !processes.isEmpty)
        checks.hasUnboundedInitialDomain = hasUnboundedInitialDomain
        checks.assumptionsOnly = fields.isEmpty && actions.isEmpty && !claims.isEmpty && claims.allSatisfy { $0.role == .assumption }
            && temporals.isEmpty && refinements.isEmpty
        checks.views = helpers.indices.filter { helpers[$0].isStateView }.map { names.helpers[$0] }
        var imports: [TLAName: ExportedModule] = [:]
        // What must hold of the settings for the constants and starting values to exist at all.
        var assumed: [TLA] = []
        for (index, constant) in constants.enumerated() {
            declarations.append(.define(names.constants[index], as: try translate.fixed(constant.value, &assumed)))
        }
        for (index, setting) in settings.enumerated() {
            if let domain = setting.domain {
                let allowed = try translate.fixed(domain, &assumed)
                assumed.append(.infix(.isIn, .name(names.settings[index]), allowed))
            }
        }
        for (index, symmetry) in symmetries.enumerated() {
            var permutations: TLA?
            for domain in symmetry.domains {
                // Permutations can be defined for a primitive set, but TLC only
                // reduces a state graph by permutations of model values.
                if !permutesModelValues(domain) { checks.primitiveSymmetries.insert(names.symmetries[index]) }
                let set = try translate.fixed(domain, &assumed)
                let group = TLA.call(TLAName(known: "Permutations"), [set])
                permutations = permutations.map { .infix(.union, $0, group) } ?? group
            }
            if let permutations { declarations.append(.define(names.symmetries[index], as: permutations)) }
        }
        if !keyClasses.isEmpty {
            try translate.keySymmetry(keyClasses, declarations: &declarations, checks: &checks)
        }
        if fields.count != 1 && !checks.assumptionsOnly {
            declarations.append(.define(names.variables, as: .tuple(names.fields.map { .name($0) })))
        }
        // A definition comes before its uses, so a helper is written after the helpers it calls.
        let queries = translate.queries
        var written: Set<Int> = []
        func write(_ index: Int) throws(ExportDefect) {
            guard written.insert(index).inserted else { return }
            let helper = helpers[index]
            for called in helper.value.calledHelpers.sorted() { try write(called) }
            declarations += try translate.helper(index)
        }
        // A carried claim asks about its own member before the holder reserves
        // room. Define that relation after its helpers but before any reader.
        // Only physical actions below contribute to Next and fairness.
        for offer in memberOffers {
            for called in offer.calledHelpers.sorted() { try write(called) }
            let parameters = offer.parameters.map { _ in translate.fresh("offerArgument") }
            let scope = Translator.Scope(parameters: parameters.map { .name($0) })
            let body = try sequencer.step(offer.body, scope)
            declarations += translate.memberOffer(parameters, relation: formula(body.transition, names, linked), defined: body.defined)
        }
        for index in helpers.indices where queries[index].isEmpty { try write(index) }
        // With one variable, `vars` would only rename it.
        let variables = fields.count == 1 ? names.fields[0] : names.variables
        // Only Next and response fairness observe the extra bits. Ordinary action
        // fairness and user properties still measure changes to the subject.
        let state: TLAName
        if replies.isEmpty {
            state = variables
        } else {
            state = translate.fresh("replyVars")
            declarations.append(.define(state, as: .tuple(stateFields.map { .name($0) })))
        }

        guard let initialOrder = initialOrder(reads: translate.reads, queries: queries) else {
            throw ExportDefect("cyclic or action-dependent starting value")
        }
        if forComparison, let failure = try translate.initialFailure(initialOrder) {
            let name = names.fresh("__SwiftTLAAnyInitialEvaluationFailure")
            checks.initialFailure = name
            declarations.append(.define(name, as: failure.predicate))
            if let events = failure.events {
                let eventSet = names.fresh("__SwiftTLAInitialFailureEvents")
                checks.initialFailureEvents = eventSet
                declarations.append(.define(eventSet, as: events))
            }
            if let record = failure.record {
                let report = names.fresh("__SwiftTLASelectedInitialFailureRecord")
                checks.initialFailureRecord = report
                declarations.append(.define(report, as: record))
                let events = TLA.ifThenElse(.name(name), .set([.name(report)]), .set([]))
                let eventSet = names.fresh("__SwiftTLAInitialFailureEvents")
                checks.initialFailureEvents = eventSet
                declarations.append(.define(eventSet, as: events))
            }
        }
        var starts: [TLA] = []
        for (index, readsState) in initialOrder {
            let field = fields[index]
            func initial(_ part: Translator.Translated) -> TLA {
                if forComparison {
                    if let defined = part.defined { starts.append(defined) }
                    return part.tla
                }
                return translate.initial(part, field: names.fields[index], readsState: readsState, assumed: &assumed)
            }
            switch field.start {
            case .value(let value):
                let rhs = initial(try translate.expression(value, .init()))
                starts.append(.infix(.equal, .name(names.fields[index]), linked?.encode(rhs, field: index) ?? rhs))
            case .anyOf(let choices):
                // TLC cannot sort a set of records with incompatible field types.
                if case .enumeration(let family) = field.type, family.isUnion, case .setLiteral(let items) = choices.kind, !items.isEmpty {
                    var alternatives: [TLA] = []
                    for item in items {
                        alternatives.append(.infix(.equal, .name(names.fields[index]), initial(try translate.expression(item, .init()))))
                    }
                    starts.append(alternatives.dropFirst().reduce(alternatives[0]) { .infix(.or, $0, $1) })
                    continue
                }
                let members = initial(try translate.members(choices, .init()))
                starts.append(.infix(.isIn, .name(names.fields[index]), members))
            }
        }
        // Lifted turns already carry the address and a weak obligation for each
        // possible id. An absent copy's presence guard disables its promise.
        for (index, action) in actions.enumerated() {
            guard let reply = names.replyWitnesses[names.actions[index]] else { continue }
            var initial = TLA.bool(false)
            for position in action.parameters.indices.reversed() {
                let parameter = action.parameters[position]
                guard case .wholeType = parameter.domain else {
                    throw ExportDefect("A fair reply requires a fixed process identity domain")
                }
                initial = .function(names.parameters[index][position], in: try translate.values(of: parameter.type), initial)
            }
            starts.append(.infix(.equal, .name(reply), initial))
        }
        for condition in assumed { declarations.append(.assume(condition)) }
        let freeze = try translate.freezeClauses(selection, declarations: &declarations)
        if !checks.assumptionsOnly { declarations.append(.define(names.initial, as: .conjunction(starts))) }

        guard let order = Self.actionOrder(actions, queries: queries) else { throw ExportDefect("cyclic enabledness queries") }
        var stepsByIndex = [TLA?](repeating: nil, count: actions.count)
        var promises = [Translator.Promise?](repeating: nil, count: actions.count)
        for index in order {
            let action = actions[index]
            for called in action.calledHelpers.sorted() { try write(called) }
            let parameters = names.parameters[index]
            let scope = Translator.Scope(parameters: parameters.map { .name($0) })
            let body = try sequencer.step(action.body, scope, action: index)
            let actionName = names.actions[index]
            // Instrument the admitted transition itself. Every alternative of one
            // request fulfills the same promise, even with no visible state change.
            let reply = names.replyWitnesses[actionName]
            var filters = freeze
            if let reply {
                func toggle(_ current: TLA, at path: ArraySlice<TLAName>) -> TLA {
                    guard let key = path.first else { return .prefix(.not, current) }
                    let field = TLA.apply(current, [.name(key)])
                    return .except(current, index: .name(key), toggle(field, at: path.dropFirst()))
                }
                filters.append(.infix(.equal, .prime(.name(reply)), toggle(.name(reply), at: parameters[...])))
            }
            let other = replies.filter { $0 != reply }
            if !other.isEmpty {
                filters.append(.prefix(.unchanged, other.count == 1 ? .name(other[0]) : .tuple(other.map { .name($0) })))
            }
            if forComparison, let safety = body.defined {
                let predicate = translate.fresh(actionName.text + "_safe")
                declarations.append(.define(predicate, parameters: parameters, as: safety))
                checks.actionSafety[actionName] = predicate
                let allowed = TLA.call(predicate, parameters.map { .name($0) })
                if let failure = safety.failure {
                    switch failure {
                    case .record:
                        let report = translate.fresh(actionName.text + "_failure")
                        declarations.append(.define(report, parameters: parameters, as: failure.value))
                        checks.actionFailure[actionName] = report
                        if let writes = failure.writes {
                            let before = translate.fresh(actionName.text + "_before")
                            declarations.append(.define(before, parameters: parameters, as: writes))
                            checks.actionBefore[actionName] = before
                        }
                        if let sites = failure.sites {
                            let name = translate.fresh(actionName.text + "_sites")
                            declarations.append(.define(name, parameters: parameters, as: sites))
                            checks.actionSites[actionName] = name
                        }
                    case .alternatives:
                        let name = translate.fresh(actionName.text + "_failures")
                        let reports = TLA.ifThenElse(allowed, .set([]), failure.reports)
                        declarations.append(.define(name, parameters: parameters, as: reports))
                        checks.choiceFailures[actionName] = name
                        checks.unorderedFailures.insert(actionName)
                    case .unordered: checks.unorderedFailures.insert(actionName)
                    }
                }
                let transition = formula(body.transition, names, linked, bulleted: false, appending: filters)
                let enabled = body.checksEachChoice ? transition : .ifThenElse(allowed, transition, .bool(false))
                declarations.append(.define(actionName, parameters: parameters, as: enabled))
            } else {
                declarations.append(.define(actionName, parameters: parameters, as: formula(body.transition, names, linked, appending: filters)))
            }

            // Whoever calls the action picks each parameter; the checker tries every choice.
            // The step must run without a trap for every choice too.
            let call = TLA.call(names.actions[index], parameters.map { .name($0) })
            var step = call
            var defined = body.defined
            var assertions = body.assertions
            var domains: [TLA] = []
            for (position, parameter) in action.parameters.enumerated().reversed() {
                let domain: Translator.Translated
                switch parameter.domain {
                case .wholeType: domain = .init(tla: try translate.values(of: parameter.type), defined: nil)
                case .members(let members):
                    domain = try translate.members(members, .init(parameters: parameters.prefix(position).map { .name($0) }))
                case .sentByHolder:
                    throw ExportDefect("\(self.name.swift).\(action.name.swift) takes `\(parameter.name.swift)` from its holder: "
                        + "export the model that holds it")
                }
                domains.insert(domain.tla, at: 0)
                step = .quantified(.exists, parameters[position], in: domain.tla, step)
                defined = Defined.all([domain.defined, Defined.forEach(parameters[position], in: domain.tla, defined)])
                assertions = assertions.mapValues { value in
                    let check = TLA.quantified(.forAll, parameters[position], in: domain.tla, value)
                    return domain.defined.map { .infix(.implies, $0, check) } ?? check
                }
            }
            if forComparison {
                let ordered = assertions.sorted { lhs, rhs in
                    (lhs.key.file, lhs.key.utf8.lowerBound) < (rhs.key.file, rhs.key.utf8.lowerBound)
                }
                for (offset, assertion) in ordered.enumerated() {
                    let check = translate.fresh(actionName.text + "_assertion" + String(offset))
                    declarations.append(.define(check, as: assertion.value))
                    checks.assertionChecks[actionName, default: []].append(check)
                    checks.invariants.append(check)
                }
            }
            if let defined {
                declarations.append(.define(names.actionsDefined[index], as: defined))
                checks.invariants.append(names.actionsDefined[index])
            }
            stepsByIndex[index] = step
            var frame = TLA.name(variables)
            var moves = translate.moves()
            if reply != nil {
                frame = .name(state)
                moves = nil
            } else if let projection = action.fairnessProjection {
                moves = nil
                let value = try translate.expression(projection, .init())
                frame = value.tla
                if let safe = value.defined {
                    let check = translate.fresh("FairnessDefined")
                    declarations.append(.define(check, as: safe))
                    checks.invariants.append(check)
                }
            }
            switch action.fairness {
            case .none: break
            case .weak, .strong:
                promises[index] = .init(kind: action.fairness == .weak ? .weak : .strong, frame: frame, step: step, bindings: [],
                    moves: moves)
            case .weakEach, .strongEach:
                promises[index] = .init(kind: action.fairness == .weakEach ? .weak : .strong, frame: frame, step: call,
                    bindings: Array(zip(parameters, domains)), moves: moves)
            }
        }
        var steps = stepsByIndex.compactMap { $0 }
        for index in helpers.indices { try write(index) }
        if !replies.isEmpty {
            for view in checks.views {
                let key = translate.fresh(view.text + "_withReplies")
                declarations.append(.define(key, as: .tuple(([view] + replies).map { .name($0) })))
                checks.witnessedViews[view] = key
            }
        }
        // Once every process has returned, the model may stay as it is: that is an end, not a
        // stop. While a process still waits and nothing can happen, TLC reports a deadlock.
        if !processes.isEmpty {
            var finished: [TLA] = []
            for process in processes {
                let ended = try translate.expression(process.finished, .init())
                finished.append(ended.tla)
            }
            // All live copies can be done (or absent) while the holder can still take an
            // input or receive a final output. Only add the terminal loop at a real end.
            if processes.contains(where: { $0.copy != nil }) {
                for step in steps { finished.append(.prefix(.not, .prefix(.enabled, step))) }
            }
            declarations.append(.define(names.terminating, as: .conjunction(finished + [.prefix(.unchanged, .name(state))])))
            steps.append(.name(names.terminating))
        }
        if !checks.assumptionsOnly {
            declarations.append(.define(names.next, as: .disjunction(steps)))
            try translate.specifications(variables: variables, state: state, steps: steps, promises: promises, into: &declarations, checks: &checks)
        }

        var actionProperties: [TLAName] = []
        var moveProperties: [TLAName] = []
        for (index, claim) in claims.enumerated() {
            let next: [TLA] = claim.role.readsMove ? names.fields.indices.map { translate.current($0, primed: true) } : []
            let condition = try translate.expression(claim.condition,
                .init(parameters: next, postStateReceiver: claim.role.postStateReceiver))
            if let defined = condition.defined {
                let safety: TLA = claim.role.readsMove ? .prefix(.always, .stepOrStutter(defined, variables))
                    : translate.statePredicate(defined, for: claim)
                declarations.append(.define(names.claimsDefined[index], as: safety))
                // An assumption reads no state, so whether it can crash is asked once too.
                if claim.role.readsMove {
                    actionProperties.append(names.claimsDefined[index])
                } else if claim.role == .assumption {
                    declarations.append(.assume(.name(names.claimsDefined[index])))
                } else {
                    checks.invariants.append(names.claimsDefined[index])
                    if claim.role == .invariant || claim.role == .reachable {
                        checks.definedness[names.claimsDefined[index]] = names.claims[index]
                    }
                }
            }
            // A claim about moves holds on every step that changes the state: `[][P]_vars`, with `previous` unprimed.
            let claimed: TLA = claim.role == .step ? .prefix(.always, .stepOrStutter(condition.tla, variables))
                : translate.statePredicate(condition.tla, for: claim)
            declarations.append(.define(names.claims[index], as: claimed))
            switch claim.role {
            case .step:
                checks.claims[names.claims[index]] = .temporal
                moveProperties.append(names.claims[index])
            case .assumption: declarations.append(.assume(.name(names.claims[index])))
            case .invariant:
                checks.claims[names.claims[index]] = .invariant
                checks.invariants.append(names.claims[index])
            case .constraint: checks.constraints.append(names.claims[index])
            case .actionConstraint: checks.actionConstraints.append(names.claims[index])
            case .reachable:
                guard let probe = names.unreached[index] else { throw ExportDefect("missing reachability probe") }
                checks.claims[names.claims[index]] = .reachable(probe: probe)
                declarations.append(.define(probe, as: .prefix(.not, .name(names.claims[index]))))
            }
        }
        // A message its receiver cannot take would wait for good and hold back every message
        // behind it. The room check is left out of each take: a full queue waits, it does not refuse.
        var takers: [TLA] = []
        var waiting: [TLA] = []
        for (index, take) in takes.enumerated() {
            var queue = translate.current(take.field.index)
            var type = fields[take.field.index].type
            // The same id must select both the queue and the receiver that can take its front. The copies are keyed
            // where the path meets their dictionary: inside it for a queue in a copy's record, else after it.
            let parameters = take.address == nil ? [] : [names.position]
            let arguments = parameters.map { TLA.name($0) }
            var domain: TLA?
            func key() {
                guard let address = take.address, domain == nil, case .dictionary(let key, let value) = type, key == address.type
                else { return }
                domain = .prefix(.domain, queue)
                queue = .apply(queue, arguments)
                type = value
            }
            for position in take.path {
                key()
                guard case .record(let declared) = type else { throw ExportDefect("a take's path leaves the records") }
                queue = .reading(queue, declared.fields[position].name)
                type = declared.fields[position].type
            }
            key()
            let step = { () throws(ExportDefect) in try sequencer.step(take.body, .init(parameters: arguments)) }
            let body = domain == nil ? try step() : try translate.insidePositions(step)
            declarations.append(.define(names.takes[index], parameters: parameters, as: formula(body.transition, names, linked)))
            let enabled = TLA.prefix(.enabled, .call(names.takes[index], arguments))
            let accepts = TLA.infix(.or, .infix(.equal, queue, .tuple([])), enabled)
            takers.append(domain.map { .quantified(.forAll, names.position, in: $0, accepts) } ?? accepts)
            let holds = TLA.infix(.notEqual, queue, .tuple([]))
            waiting.append(domain.map { .quantified(.exists, names.position, in: $0, holds) } ?? holds)
        }
        if !takers.isEmpty {
            declarations.append(.define(names.unaccepted, as: .conjunction(takers)))
            checks.invariants.append(names.unaccepted)
        }
        // A message waits and no step at all can run, not even an input: the message waits for good, and that is a
        // finding (Alex, 23 Dec 2026), also when every process has returned. `Terminating` is no step here.
        if !waiting.isEmpty {
            // On one line: `a \/ b => ENABLED (s \/ t)`.
            func any(_ terms: [TLA]) -> TLA { terms.dropFirst().reduce(terms.first ?? .bool(false)) { .infix(.or, $0, $1) } }
            let stuck = TLA.infix(.implies, any(waiting), .prefix(.enabled, any(stepsByIndex.compactMap { $0 })))
            declarations.append(.define(names.stuck, as: stuck))
            checks.invariants.append(names.stuck)
        }
        for (index, temporal) in temporals.enumerated() {
            let parameters = names.temporalParameters[index]
            let scope = Translator.Scope(parameters: parameters.map { .name($0) })
            let translated = try translate.temporal(temporal.shape, scope, variables: variables)
            var formula = translated.formula
            var defined = translated.statesDefined
            var stepsDefined = translated.stepsDefined
            for (position, parameter) in temporal.parameters.enumerated().reversed() {
                let domain: Translator.Translated
                switch parameter.domain {
                case .wholeType: domain = .init(tla: try translate.values(of: parameter.type), defined: nil)
                case .members(let members):
                    domain = try translate.members(members, .init(parameters: parameters.prefix(position).map { .name($0) }))
                case .sentByHolder: throw ExportDefect("a claim's parameter needs its values")
                }
                formula = .quantified(.forAll, parameters[position], in: domain.tla, formula)
                defined = Defined.all([domain.defined, Defined.forEach(parameters[position], in: domain.tla, defined)])
                stepsDefined = Defined.forEach(parameters[position], in: domain.tla, stepsDefined)
            }
            if let stepsDefined {
                let safety = TLA.prefix(.always, .stepOrStutter(stepsDefined, variables))
                let combined = defined.map { TLA.infix(.and, .prefix(.always, $0), safety) } ?? safety
                declarations.append(.define(names.temporalsDefined[index], as: combined))
                actionProperties.append(names.temporalsDefined[index])
            } else if let defined {
                declarations.append(.define(names.temporalsDefined[index], as: defined))
                checks.invariants.append(names.temporalsDefined[index])
            }
            if defined != nil || stepsDefined != nil {
                checks.definedness[names.temporalsDefined[index]] = names.temporals[index]
            }
            checks.claims[names.temporals[index]] = .temporal
            declarations.append(.define(names.temporals[index], as: formula))
            if forComparison {
                try translate.partition(temporal, name: names.temporals[index], variables: variables,
                    bindings: temporalBindings[index], declarations: &declarations, checks: &checks)
            }
        }
        // A refinement: the target's own module, its settings and variables replaced by what this
        // model's state gives them, and its specification as a property of this one.
        for (index, refinement) in refinements.enumerated() {
            let target = refinement.target
            let targetNames = try Names(target)
            guard targetNames.replyWitnesses.isEmpty else {
                throw ExportDefect("A refinement cannot map hidden service reply witnesses from subject fields")
            }
            var substitutions: [(TLAName, TLA)] = []
            var defined: [TLA?] = []
            let destinations = target.settings.map(\.type) + target.fields.map(\.type)
            let inputs = zip(targetNames.settings + targetNames.fields, refinement.settings + refinement.fields)
            for ((name, value), destination) in zip(inputs, destinations) {
                let translated = try translate.expression(value, .init())
                substitutions.append((name, translated.tla))
                defined.append(translated.defined)
                if value.type != destination { defined.append(try translate.belongs(translated.tla, to: destination)) }
            }
            for (text, token) in targetNames.modelValueSymbols.sorted(by: { $0.key < $1.key }) {
                guard let local = names.modelValueSymbols[text] else { throw ExportDefect("Missing model value \(text)") }
                substitutions.append((token, .name(local)))
            }
            for pool in targetNames.pools { substitutions.append((pool, .name(pool))) }
            // The target's own `None` is this module's.
            let imported = try target.exported(forComparison: false, inheritedWords: translate.words != nil).module
            imports[names.refinementTargets[index]] = imported
            if imported.declaresNone {
                translate.needsNone()
                substitutions.append((targetNames.none, .name(names.none)))
            }
            if let defined = Defined.all(defined) {
                declarations.append(.define(names.refinementsDefined[index], as: defined))
                checks.invariants.append(names.refinementsDefined[index])
                checks.definedness[names.refinementsDefined[index]] = names.refinements[index]
            }
            declarations.append(.instance(names.refinementTargets[index], of: targetNames.module, with: substitutions))
            let instance = names.refinementTargets[index]
            checks.claims[names.refinements[index]] = .refinement(instance: instance, behavior: refinement.behavior)
            let property: TLA
            switch refinement.behavior {
            case .specification:
                property = .name(targetNames.specification, in: instance)
            case .initialAndNext:
                let state = names.refinementStates[index]
                let mapped = substitutions.dropFirst(target.settings.count).prefix(target.fields.count).map(\.1)
                declarations.append(.define(state, as: .tuple(mapped)))
                let step = TLA.stepOrStutter(.name(targetNames.next, in: instance), state)
                property = .infix(.and, .name(targetNames.initial, in: instance), .prefix(.always, step))
            }
            declarations.append(.define(names.refinements[index], as: property))
        }
        var typed: [TLA] = []
        for (index, field) in fields.enumerated() { typed.append(try translate.belongs(translate.current(index), to: field.type)) }
        declarations += translate.typeDeclarations
        if !checks.assumptionsOnly { declarations.append(.define(names.typeInvariant, as: .conjunction(typed))) }

        let configured = try translate.settings(&declarations, suppliedByInstance: inheritedWords)
        var prelude: [TLADeclaration] = []
        if translate.needsWordDivision, let words = translate.words { prelude += words.divisionDeclarations() }
        for definition in Prelude.closure(of: translate.prelude) {
            if let arity = definition.recursiveArity { prelude.append(.recursive(definition.name, arity: arity)) }
            prelude.append(definition.declaration(fresh: names.fresh, words: translate.words))
            if definition == .mapSum, let words = translate.words, forComparison {
                prelude.append(.recursive(words.sumOperands, arity: 2))
                prelude.append(words.sortedSumOperands(fresh: names.fresh))
            }
        }
        declarations.insert(contentsOf: prelude, at: preludeAt)
        if translate.usesNone { declarations.insert(.constants([names.none]), at: 0) }
        var modules = translate.modules
        if !symmetries.isEmpty || !freeze.isEmpty { modules.insert(.tlc) }
        if runsUntranslatedSwift { modules.insert(.tlc) }
        var extending = modules.sorted().map { TLAName(known: $0.rawValue) }
        if runsUntranslatedSwift { extending.append(TLAName(known: UntranslatedResults.module(of: names.module.text))) }
        if translate.usesNone { checks.constants.append(.init(name: names.none, value: names.none.text)) }
        for (text, token) in names.modelValueSymbols.sorted(by: { $0.key < $1.key }) {
            checks.constants.append(.init(name: token, value: text))
        }
        checks.constants += configured
        // A pool is a set of model values. An unspecified size leaves the set open for the check.
        for (index, pool) in names.poolDefinitions.enumerated() {
            let ids = pool.size == nil ? nil : "{\(pool.ids.joined(separator: ", "))}"
            checks.constants.append(.init(name: names.pools[index], value: ids))
        }
        if !checks.assumptionsOnly { checks.invariants.append(names.typeInvariant) }
        checks.properties = moveProperties + names.temporals + names.refinements + actionProperties
        if linked != nil && !names.temporals.isEmpty {
            // The linked plan covers every state claim. A temporal run always uses the concrete module.
            let excluded = Set(names.temporals)
            checks.properties.removeAll { excluded.contains($0) }
            let obligations = checks.definedness
            checks.invariants.removeAll { excluded.contains(obligations[$0] ?? $0) }
            checks.definedness = obligations.filter { !excluded.contains($0.value) }
            for name in excluded { checks.claims.removeValue(forKey: name) }
            checks.temporalPartitions = [:]
        }
        for (index, symmetry) in symmetries.enumerated() where symmetry.domains.contains(where: { domain in
            guard case .set(.enumeration(let family)) = domain.type else { return false }
            return translate.orderedFamilies.contains(family)
        }) {
            checks.orderedChoiceSymmetries.insert(names.symmetries[index])
        }
        let module: TLAModule
        do {
            module = try TLAModule(name: names.module, extending: extending, declarations, wordDefinitions: translate.words?.definitionSyntax() ?? [])
        } catch {
            throw ExportDefect("Cannot write the 64-bit integer operators: \(error)")
        }
        let source = FormalStringEncoding.declare(in: module.text, configuration: checks.configuration)
        var exported = ExportedModule(tla: source, checks: checks, identifiers: ExportedNames(names, self),
            imports: imports, declaresNone: translate.usesNone)
        if runsUntranslatedSwift {
            exported.results = UntranslatedResults.text(of: names.module.text, rows: [])
            let untranslated = actions.indices.filter { actions[$0].runsUntranslatedSwift }
            exported.untranslatedActions = untranslated.map { names.actions[$0].text }
            exported.untranslatedMethods = untranslated.map { actions[$0].name.swift }
        }
        return (module, exported)
    }

    /// One formula for a step: its guards, the new value of each assigned field, and the rest
    /// unchanged.
    ///
    /// The outermost list is bulleted, one conjunct per line. The arms of an `IF` are written on
    /// one line with `/\\`: a bulleted list inside another is placed by column, and laying that
    /// out is the formatter's job, which this path does not use yet.
    private func formula(_ transition: Transition, _ names: Names, _ linked: LinkedEncoding?,
                         bulleted: Bool = true, appending filters: [TLA] = []) -> TLA {
        var conjuncts: [TLA] = []
        var current = transition
        while case .guarded(let condition, let rest) = current {
            conjuncts.append(condition)
            current = rest
        }
        switch current {
        case .guarded:
            break
        case .checked(let safe, let rest):
            conjuncts.append(.ifThenElse(safe, formula(rest, names, linked, bulleted: false), .bool(false)))
        case .pick(let name, let domain, let rest):
            conjuncts.append(.quantified(.exists, name, in: domain, formula(rest, names, linked, bulleted: false)))
        case .bind(let name, let value, let rest):
            conjuncts.append(.letIn(name, value, formula(rest, names, linked, bulleted: false)))
        case .once(let name, let value, let rest):
            conjuncts.append(.quantified(.exists, name, in: .set([value]), formula(rest, names, linked, bulleted: false)))
        case .branch(let condition, let yes, let no):
            conjuncts.append(.ifThenElse(condition, formula(yes, names, linked, bulleted: false), formula(no, names, linked, bulleted: false)))
        case .results(let action, let key):
            // What the check saw: each state and argument the action ran from, and the states it gave. A state TLC
            // reaches that the check never ran the action from stops TLC, so the two searches cannot quietly differ.
            let entry = TLA.tuple([.string(action), key])
            let table = TLA.name(TLAName(known: UntranslatedResults.operator))
            conjuncts.append(.call(TLAName(known: "Assert"), [
                .infix(.isIn, entry, .prefix(.domain, table)),
                .string("TLC reached a state that #check never ran \(action) from")]))
            let result = TLAName(known: "swift_result")
            let writes = UntranslatedResults.fieldOrder(names.fields).enumerated().map { position, index in
                TLA.infix(.equal, .prime(.name(names.fields[index])), .apply(.name(result), [.int(position + 1)]))
            }
            let all = writes.dropFirst().reduce(writes.first ?? .bool(true)) { TLA.infix(.and, $0, $1) }
            conjuncts.append(.quantified(.exists, result, in: .apply(table, [entry]), all))
        case .update(let assigned):
            for index in fields.indices {
                if let value = assigned[index] {
                    let stored = linked?.encode(value, field: index) ?? value
                    conjuncts.append(.infix(.equal, .prime(.name(names.fields[index])), stored))
                }
            }
            let untouched = fields.indices.filter { assigned[$0] == nil }.map { TLA.name(names.fields[$0]) }
            if !untouched.isEmpty {
                conjuncts.append(.prefix(.unchanged, untouched.count == 1 ? untouched[0] : .tuple(untouched)))
            }
        }
        conjuncts += filters
        if bulleted { return .conjunction(conjuncts) }
        guard let first = conjuncts.first else { return .bool(true) }
        return conjuncts.dropFirst().reduce(first) { .infix(.and, $0, $1) }
    }
}

extension Translator {
    /// A configured goal can be constant. TLC still needs a state predicate
    /// for INVARIANT, including the negation of a reachability goal.
    func statePredicate(_ predicate: TLA, for claim: Model.Claim) -> TLA {
        guard claim.role == .invariant || claim.role == .reachable,
              let first = names.fields.first, !hasStateLevel(claim.condition) else { return predicate }
        return .infix(.and, predicate, .infix(.equal, .name(first), .name(first)))
    }

    /// Swift evaluates every argument. TLA+ substitutes only the arguments an
    /// operator uses, so passing a field to a constant operator gives no witness.
    private func hasStateLevel(_ expression: Expr) -> Bool {
        enum Input: Hashable { case state, argument(Int), local(LocalID) }
        var helpers: [HelperID: Set<Input>] = [:]
        func inputs(_ expression: Expr) -> Set<Input> {
            switch expression.kind {
            case .field, .enabled, .memberEnabled: return [.state]
            case .parameter(let id): return [.argument(id.index)]
            case .local(let id): return [.local(id)]
            case .binding(let id, let value, let body):
                var result = inputs(body)
                if result.remove(.local(id)) != nil { result.formUnion(inputs(value)) }
                return result
            case .call(let id, let arguments):
                if helpers[id] == nil {
                    // Ignore a recursive edge. At worst we add a redundant witness.
                    helpers[id] = []
                    helpers[id] = inputs(model.helpers[id.index].value)
                }
                var result = Set<Input>()
                for input in helpers[id] ?? [] {
                    if case .argument(let index) = input {
                        result.formUnion(inputs(arguments[index]))
                    } else {
                        result.insert(input)
                    }
                }
                return result
            default:
                return expression.children.reduce(into: Set<Input>()) { $0.formUnion(inputs($1)) }
            }
        }
        return inputs(expression).contains(.state)
    }

    /// TLC's configuration grammar has no tuples, records or functions. Bind those
    /// settings to definitions in the module, before collecting the required imports.
    func settings(_ declarations: inout [TLADeclaration], suppliedByInstance: Bool) throws(ExportDefect) -> [ExportedConfiguration.Constant] {
        var constants = try keyConstants(&declarations)
        for (index, setting) in model.settings.enumerated() {
            let name = names.settings[index]
            guard let value = setting.value else {
                guard words == nil || suppliedByInstance else { throw ExportDefect("Supply every setting for a model using 64-bit integers") }
                constants.append(.init(name: name, value: nil))
                continue
            }
            guard value.isSettingLiteral, !value.canTrapItself else {
                throw ExportDefect("the value of `\(setting.name.swift)` must be a literal that cannot trap")
            }
            var traps: [TLA] = []
            let direct = words == nil && value.isConfigurationValue
            let written = direct ? try configuration(value, &traps) : try fixed(value, &traps)
            if direct {
                constants.append(.init(name: name, value: written.text))
            } else {
                let definition = names.fresh((words?.prefix ?? "__SwiftTLA") + "Setting" + String(index))
                declarations.append(.define(definition, as: written))
                constants.append(.init(name: name, value: definition.text, replacement: true))
            }
        }
        return constants
    }

    /// A configuration names the formal value itself, even when its module identifier moved aside.
    func configuration(_ value: Expr, _ traps: inout [TLA]) throws(ExportDefect) -> TLA {
        if case .keyValue(let atom) = value.kind { return try key(atom, configuration: true) }
        if case .setLiteral(let members) = value.kind {
            var values: [TLA] = []
            for member in members { values.append(try configuration(member, &traps)) }
            return .set(values)
        }
        if case .enumCase(let index, _) = value.kind, case .enumeration(let family) = value.type,
            family.cases[index].isModelValue, let name = TLAName(family.cases[index].text) {
            return .name(name)
        }
        return try fixed(value, &traps)
    }
}

extension Expr {
    var isSettingLiteral: Bool {
        switch kind {
        case .bool, .int, .string, .keyValue, .none: true
        case .enumCase, .record, .arrayLiteral, .dictionaryLiteral, .setLiteral,
            .apply(.intNegate, _), .apply(.optionalSome, _), .apply(.fixedDomain, _):
            children.allSatisfy(\.isSettingLiteral)
        default: false
        }
    }

    /// One member that needs a module definition moves the whole set there.
    var isConfigurationValue: Bool {
        switch kind {
        case .keyValue(let value): return value.isConfigurationValue
        case .bool: return true
        case .string(let text): return TLCConfigurationLiteral.accepts(text)
        case .int(let number): return TLCConfigurationLiteral.accepts(number)
        case .enumCase(let index, _):
            guard case .enumeration(let declared) = type, !declared.tagged else { return false }
            let item = declared.cases[index]
            switch item.encoding {
            case .integer(let number): return TLCConfigurationLiteral.accepts(number)
            case .string: return TLCConfigurationLiteral.accepts(item.text)
            case .modelValue: return true
            }
        case .setLiteral(let elements): return elements.allSatisfy(\.isConfigurationValue)
        default: return false
        }
    }
}

extension Model {
    private func permutesModelValues(_ domain: Expr) -> Bool {
        guard case .set(.enumeration(let family)) = domain.type else { return false }
        if family.cases.allSatisfy(\.isModelValue) { return true }
        // Some enums also contain a string sentinel. A supplied setting
        // can still select just the cases encoded as model values.
        guard case .setting(let id) = domain.kind, let supplied = settings[id.index].value,
            case .setLiteral(let members) = supplied.kind else { return false }
        return members.allSatisfy { member in
            guard case .enumCase(let index, _) = member.kind else { return false }
            return family.cases[index].isModelValue
        }
    }
}
