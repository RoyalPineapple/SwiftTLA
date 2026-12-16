import SwiftSyntax
import SwiftTLA

extension SwiftEmitter {
    private func processLocation(_ id: ControlLocationID) -> String { "_TurnLocation\(id.ordinal)" }

    private func processTypes(_ edge: NativeProcessTransitionPlan.Edge) -> String {
        "_Process0, \(processLocation(edge.from)), \(processLocation(edge.to))"
    }

    func processTransitionDeclarations() throws -> [DeclSyntax] {
        let edges = model.processTransitionPlans.sorted { $0.key.ordinal < $1.key.ordinal }
        guard let counter = edges.first?.value.counter else { return [] }
        guard edges.allSatisfy({ $0.value.counter == counter && !$0.value.allowsPending }) else {
            throw unsupported("typed Unit process transition layout")
        }
        let locations = Set(edges.flatMap { [$0.value.from, $0.value.to] }).sorted { $0.ordinal < $1.ordinal }
        let markers = locations.map { id in
            """
            private enum \(processLocation(id)): SwiftTLA._NativeProcessLocation {
                static let location = _ControlLocation.location\(id.ordinal)
            }
            """
        }
        let factories = edges.map { id, edge in
            """
            static func complete\(id.ordinal)(state: State, entry: Snapshot, freshness: SwiftTLA._NativeProcessFreshness) -> Self
            where Process == _Process0, From == \(processLocation(edge.from)), To == \(processLocation(edge.to)) {
                Self(state: state, entry: entry, freshness: freshness)
            }
            """
        }
        let slot = variable(counter)
        return try nativeDeclarations("""
        private enum _Process0 {}
        \(markers.joined(separator: "\n"))
        private struct PreparedTransition<Process, From: SwiftTLA._NativeProcessLocation, To: SwiftTLA._NativeProcessLocation>: ~Copyable
        where From.Location == _ControlLocation, To.Location == _ControlLocation {
            private let state: State
            private let entry: Snapshot
            private let freshness: SwiftTLA._NativeProcessFreshness

            private init(state: State, entry: Snapshot, freshness: SwiftTLA._NativeProcessFreshness) {
                self.state = state
                self.entry = entry
                self.freshness = freshness
            }

            \(factories.joined(separator: "\n"))

            consuming func successor(from live: Snapshot, freshness liveFreshness: SwiftTLA._NativeProcessFreshness) throws -> Snapshot {
                guard SwiftTLA._nativeProcessFreshnessMatches(freshness, liveFreshness), SwiftTLA._nativeEqual(entry, live),
                      SwiftTLA._nativeEqual(live.\(slot), From.location) else {
                    throw GeneratedMachineError.noMatchingSuccessor
                }
                return Snapshot(state: state, \(slot): To.location)
            }
        }

        private enum _TurnPreparation<Process, From: SwiftTLA._NativeProcessLocation, To: SwiftTLA._NativeProcessLocation>: ~Copyable
        where From.Location == _ControlLocation, To.Location == _ControlLocation {
            case disabled
            case completed(PreparedTransition<Process, From, To>)
        }
        """)
    }

    mutating func processActionImplementation(
        _ action: CompiledAction, edge: NativeProcessTransitionPlan.Edge, name: String
    ) throws -> (declarations: [DeclSyntax], body: StepBody) {
        guard action.bindings.isEmpty, machineArguments.isEmpty, !convertsAuthoredStorage, !edge.allowsPending,
              case .straightLine(let steps) = stepShape(for: action, body: action.body, retainsOrderedProcessFailures: true),
              case .predicate(let entry, _)? = steps.first, entry.operation == .equal,
              entry.children.count == 2, entry.children[0].operation == .stateVariable(edge.counter),
              matchesProcessLocation(entry.children[1], edge.from), entry.guardObservation == nil else {
            throw unsupported("typed Unit process entry for \(name)")
        }
        var payload: [CompactStep] = []
        var foundDestination = false
        for step in steps.dropFirst() {
            switch step {
            case .write(let target, let value, _) where target == edge.counter:
                guard !foundDestination, matchesProcessLocation(value, edge.to) else {
                    throw unsupported("typed Unit process destination for \(name)")
                }
                foundDestination = true
            case .binding(_, let value, _), .write(_, let value, _), .predicate(let value, _):
                guard !readsProcessControl(value, counter: edge.counter), !step.readsEnabledness else {
                    throw unsupported("typed Unit process operand for \(name)")
                }
                payload.append(step)
            case .condition, .otherwise, .end, .choice:
                throw unsupported("typed Unit process branch for \(name)")
            }
        }
        guard foundDestination else { throw unsupported("missing typed Unit process destination for \(name)") }

        let body = try stepBody(action, steps: payload, name: name, recordsOrderedProcessFailures: true)
        let copies = try body.variables.filter(\.writes).map { "var \(variable($0.id)) = \(try stateValue($0.id))" }
        let prepare = try stepBodyCall(body, action: action, value: { id, writes in
            try writes ? variable(id) : stateValue(id)
        }, context: "context", arm: "arm")
        let written = body.written
        let state = try executionPublicState { id in try written.contains(id) ? variable(id) : stateValue(id) }
        let ordinal = action.id.ordinal
        let declarations = try nativeDeclarations("""
        private static func _prepareTurn\(ordinal)(
            from state: Snapshot, freshness: SwiftTLA._NativeProcessFreshness,
            checking context: inout CheckingContext<CheckingRegisters>?, entering arm: inout \(nativeIntType)?
        ) throws -> _TurnPreparation<\(processTypes(edge))> {
            guard SwiftTLA._nativeEqual(state.\(variable(edge.counter)), \(processLocation(edge.from)).location) else { return .disabled }
            \(copies.joined(separator: "\n"))
            guard \(prepare) else { return .disabled }
            return .completed(.complete\(ordinal)(state: \(state), entry: state, freshness: freshness))
        }
        """)
        return ([body.declaration] + declarations, body)
    }

    func processVisitorBody(_ action: ActionID, edge: NativeProcessTransitionPlan.Edge) -> String {
        """
        let freshness = SwiftTLA._NativeProcessFreshness()
        var arm: \(nativeIntType)? = nil
        let prepared: _TurnPreparation<\(processTypes(edge))>
        do {
            prepared = try Self._prepareTurn\(action.ordinal)(from: state, freshness: freshness, checking: &context, entering: &arm)
        } catch let failure as NativeMachineEvaluationError where SwiftTLA._nativeIsModelEvaluationFailure(failure) {
            return [failure]
        }
        switch consume prepared {
        case .disabled: return []
        case .completed(let turn):
            let successor = try turn.successor(from: state, freshness: freshness)
            defer { SwiftTLA._nativePublishSingleBranchYield(&context, arm: arm) }
            try visit(successor)
            return []
        }
        """
    }

    func processCommitBody(_ action: ActionID) -> String {
        """
        var context: CheckingContext<CheckingRegisters>? = nil
        var arm: \(nativeIntType)? = nil
        let prepared = try Self._prepareTurn\(action.ordinal)(
            from: _execution, freshness: _processFreshness, checking: &context, entering: &arm)
        switch consume prepared {
        case .disabled: throw GeneratedMachineError.noMatchingSuccessor
        case .completed(let turn):
            _execution = try turn.successor(from: _execution, freshness: _processFreshness)
            return true
        }
        """
    }

    private func matchesProcessLocation(_ value: IRExpr, _ id: ControlLocationID) -> Bool {
        value.children.isEmpty && (value.operation == .controlLocation(id) || value.operation == .value(.controlLocation(id)))
    }

    private func readsProcessControl(_ value: IRExpr, counter: VariableID) -> Bool {
        var pending = [value]
        while let operand = pending.popLast() {
            if operand.operation == .stateVariable(counter) { return true }
            pending.append(contentsOf: operand.children)
        }
        return false
    }
}
