import SwiftTLA

/// The permitted control edges come from adjacent authored calls, then bind to returned control declarations.
enum NativeProcessTransitionPlan {
    struct Edge: Sendable {
        let call: ProcessTransitionSource.Call
        let counter: VariableID
        let from: ControlLocationID
        let to: ControlLocationID
        /// The steps of the turn without its entry guard and its control write, which `from` and `to` replace.
        /// Nil when the turn has no supported one-body form; the emitter rejects it.
        let payload: [CompactStep]?
        var writtenFields: Set<VariableID> { Set(payload?.compactMap(\.writeTarget) ?? []) }
        var callOrdinal: Int { call.ordinal }
        var allowsPending: Bool { false }
    }

    static func resolve(program: IRProgram, surface: GeneratedSurface, api: GeneratedMachineAPI) throws -> [ActionID: Edge] {
        guard let source = surface.processTransitionSource, surface.authoredHeader?.state == "State",
              surface.effectsType == nil, surface.pair == nil, program.layout.parameters.isEmpty,
              program.behavior.initialInvariant == nil else { return [:] }
        let hidden = program.layout.variables.filter { !$0.exposesPublicState }
        guard hidden.count == 1, let declaration = hidden.first, declaration.declaration.origin == .programCounter,
              program.variableTypes[declaration.id] == .controlLocation,
              program.layout.variables.allSatisfy({ variable in
                  variable.id == declaration.id || program.variableTypes[variable.id] == .int || program.variableTypes[variable.id] == .bool
              }) else { return [:] }
        let counter = declaration.id
        let locations = try source.calls.map {
            try location(program, owner: .sequential(algorithm: source.owner), name: $0.formalName)
        }
        let done = CompilerControlSymbol.done.rawValue
        let terminal = try location(program, owner: .generated(algorithm: source.owner, purpose: done), name: done)
        guard program.behavior.actions.count == source.calls.count + 1,
              program.behavior.actions.last?.isTermination == true,
              let entry = program.behavior.initializations.first(where: { $0.variable == counter }),
              case .value(let value) = entry.initialization, let first = locations.first, matches(value, location: first) else {
            throw mismatch(source.owner, "the registered process does not start at its first authored call or stop at its own exit")
        }

        var edges: [ActionID: Edge] = [:]
        for (index, call) in source.calls.enumerated() {
            let from = locations[index]
            let to = locations.indices.contains(index + 1) ? locations[index + 1] : terminal
            let action = program.behavior.actions[index]
            guard !action.isTermination,
                  action.declaration.name.utf8.elementsEqual(call.formalName.utf8),
                  let exposed = api.actions.first(where: { $0.compiledAction == action.id }), exposed.bindings.isEmpty,
                  exposed.swiftIdentifier.filter({ $0 != "`" }).utf8.elementsEqual(call.swiftName.utf8) else {
                throw mismatch(call.formalName, "the authored call occurrence has a different returned action")
            }
            guard let entry = try entryGuard(of: action, counter: counter, from: from, to: to, call: call) else { return [:] }
            edges[action.id] = Edge(call: call, counter: counter, from: from, to: to,
                payload: payload(of: action, after: entry, counter: counter, layout: program.layout))
        }
        return edges
    }

    private static func location(_ program: IRProgram, owner: ControlOwner, name: String) throws -> ControlLocationID {
        let matches = program.layout.controlLocations.filter {
            $0.owner == owner && $0.sourceName.utf8.elementsEqual(name.utf8)
        }
        guard matches.count == 1, let found = matches.first else {
            throw mismatch(name, "expected one returned location owned by the authored process")
        }
        return found.id
    }

    private static func payload(
        of action: CompiledAction, after entry: IRExpr, counter: VariableID, layout: DeclTable
    ) -> [CompactStep]? {
        guard entry.guardObservation == nil, case .straightLine(let steps) = StepShape.read(action.body, in: layout),
              case .predicate(let first, _)? = steps.first, first.hasSameOccurrence(as: entry) else { return nil }
        return steps.dropFirst().filter { $0.writeTarget != counter }
    }

    /// The guard that reads `from`, in a turn that writes `to` once and whose other operands read neither the control nor ENABLED.
    /// Nil when the turn branches, chooses or has such an operand: the process takes the ordinary route.
    private static func entryGuard(
        of action: CompiledAction, counter: VariableID, from: ControlLocationID, to: ControlLocationID, call: ProcessTransitionSource.Call
    ) throws -> IRExpr? {
        guard action.bindings.isEmpty else { return nil }
        var work = [action.body]
        var entry: IRExpr?
        var commitsExit = false
        while let node = work.popLast() {
            switch node {
            case .and(let left, let right):
                work.append(right)
                work.append(left)
            case .guard_(let guardValue):
                if entry == nil {
                    guard guardValue.operation == .equal, guardValue.children.count == 2,
                          guardValue.children[0].operation == .stateVariable(counter), guardValue.children[0].children.isEmpty,
                          matches(guardValue.children[1], location: from) else {
                        throw mismatch(call.formalName, "the returned entry guard does not read the authored control location")
                    }
                    entry = guardValue
                } else if guardValue.booleanConstant == false || readsControlOrEnabledness(guardValue, counter: counter) {
                    return nil
                }
            case .define(_, let value, let body):
                guard !readsControlOrEnabledness(value, counter: counter) else { return nil }
                work.append(body)
            case .assign(let target, let value) where target == counter:
                guard !commitsExit, matches(value, location: to) else {
                    throw mismatch(call.formalName, "the returned control write does not advance to the next authored call or exit")
                }
                commitsExit = true
            case .assign(_, let value):
                guard !readsControlOrEnabledness(value, counter: counter) else { return nil }
            case .unchanged:
                continue
            case .or, .ifElse, .existsAction:
                return nil
            }
        }
        guard let entry, commitsExit else { throw mismatch(call.formalName, "the completed turn omits its entry or destination") }
        return entry
    }

    /// ENABLED reads the whole snapshot, the control included. The one body of a turn receives only its own fields.
    private static func readsControlOrEnabledness(_ expression: IRExpr, counter: VariableID) -> Bool {
        var pending = [expression]
        while let operand = pending.popLast() {
            if operand.operation == .stateVariable(counter) { return true }
            if case .enabledAction = operand.operation { return true }
            pending.append(contentsOf: operand.children)
        }
        return false
    }

    private static func matches(_ expression: IRExpr, location: ControlLocationID) -> Bool {
        expression.children.isEmpty && (expression.operation == .controlLocation(location)
            || expression.operation == .value(.controlLocation(location)))
    }

    private static func mismatch(_ name: String, _ detail: String) -> CompilationDiagnostic {
        .init(code: .compilationIdentityMismatch, stage: .validation, path: "native.process.\(name)",
            expected: "the control edge of the authored call occurrence", actual: detail,
            nextSafeAction: "Report the turn whose returned control differs from the authored process.")
    }
}
