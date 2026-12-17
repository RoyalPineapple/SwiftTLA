import SwiftTLA

/// Requires every bound-value read to be inside the scope of its binder's declaration.
/// The reads that a node leaves undeclared do not depend on where the node occurs. The walk therefore visits a
/// shared node once, and each root compares its undeclared reads with its own scope.
struct BinderScopeCheck {
    private let parameters: Set<BinderID>
    /// The bodies that a LET or a lambda encloses. Specialization replaces them with functions.
    private let operators: CompiledOperators
    private var undeclared: [IRExpr: Set<BinderID>] = [:]

    init(parameters: [CompiledParameterLayout], operators: CompiledOperators = .init()) {
        self.parameters = Set(parameters.map(\.binder))
        self.operators = operators
    }

    mutating func require(_ expression: IRExpr, in scope: IRStructuralScope, at path: @autoclosure () -> String) throws {
        let missing = undeclaredReads(of: expression).filter { !parameters.contains($0) && !scope.declares($0) }
        guard let binder = missing.min(by: { $0.ordinal < $1.ordinal }) else { return }
        throw CompilationDiagnostic(code: .outOfScopeReference, stage: .validation,
            path: "\(path()).binder[\(binder.ordinal)]", expected: "a read inside the scope of its declaration",
            actual: "no declaration for the binder in this scope", nextSafeAction: "Report this compiler resolution failure.")
    }

    private mutating func undeclaredReads(of root: IRExpr) -> Set<BinderID> {
        var pending = [(node: root, operandsDone: false)]
        while let (node, operandsDone) = pending.popLast() {
            if undeclared[node] != nil { continue }
            if !operandsDone {
                pending.append((node, true))
                forEachOperand(of: node) { operand, _ in pending.append((operand, false)) }
                continue
            }
            var reads: Set<BinderID> = []
            if case .boundValue(let binder) = node.operation { reads.insert(binder) }
            forEachOperand(of: node) { operand, binders in
                // A set is copied only where a binder closes or two different sets meet.
                guard var inner = undeclared[operand], !inner.isEmpty else { return }
                for binder in binders { inner.remove(binder) }
                if reads.isEmpty { reads = inner } else { reads.formUnion(inner) }
            }
            undeclared[node] = reads
        }
        return undeclared[root] ?? []
    }

    /// Visits each operand with the binders that the node declares for it.
    private func forEachOperand(of node: IRExpr, _ visit: (IRExpr, [BinderID]) -> Void) {
        func visitDefinition(_ id: OperatorID) {
            guard let definition = operators[id] else { return }
            visit(definition.body, definition.parameters.compactMap(\.valueBinder))
            if let domain = definition.domain { visit(domain, []) }
        }
        node.forEachStructuralOperand { role, operand in visit(operand, node.operation.binders(over: role)) }
        switch node.operation {
        case .letIn(let declarations):
            for id in declarations { visitDefinition(id) }
        case .operatorApplication(let operation, let arguments):
            if case .lambda(let id, _) = operation { visitDefinition(id) }
            for argument in arguments {
                switch argument {
                case .value(let value): visit(value, [])
                case .operator(.lambda(let id, _)): visitDefinition(id)
                case .operator(.reference): break
                }
            }
        default: break
        }
    }
}

extension CompiledOperation {
    /// The binders that this operation declares for one of its operands.
    fileprivate func binders(over operand: IRExpr.OperandRole) -> [BinderID] {
        switch (self, operand) {
        case (.letValue(let binder, _), .ordinary(1)), (.setFilter(let binder), .ordinary(1)),
             (.sequenceSelect(let binder), .ordinary(1)), (.functionLiteral(let binder), .ordinary(1)),
             (.forAll(let binder), .ordinary(1)), (.exists(let binder), .ordinary(1)),
             (.choose(let binder), .ordinary(1)), (.setMap(let binder), .ordinary(0)):
            [binder]
        case (.foldFunction(let fold), .fold(.body)): [fold.member, fold.accumulator]
        case (.variantSwitch(let selection), .variant(.body(let index))):
            selection.arm(at: index).boundPayloads.map(\.binder)
        default: []
        }
    }
}

extension IRStructuralScope {
    fileprivate func declares(_ binder: BinderID) -> Bool {
        var remaining = bindings
        while case .binding(let declared, let outer) = remaining {
            if declared == binder { return true }
            remaining = outer
        }
        return false
    }
}

extension CompiledTypeInputs: CompiledDeclarations {
    var behavior: CompiledBehavior { semantics.behavior }
    var formalModuleReplacements: [CompiledFormalModuleReplacement] { semantics.formalModuleReplacements }

    /// Checking keeps the type of a binder after its scope ends, so it cannot find a read outside that scope.
    func requireBindersInScope() throws {
        let operators = semantics.operators
        var scopes = BinderScopeCheck(parameters: layout.parameters, operators: operators)
        try visitDeclaredExpressions(observe: { _, _ in }) { expression, scope, _ in
            try scopes.require(expression, in: scope, at: path(of: scope.owner))
        }
        for id in operators.formalDefinitionIDs + operators.recursiveFunctionIDs {
            guard let definition = operators[id] else { continue }
            let scope = IRStructuralScope().binding(definition.parameters.compactMap(\.valueBinder))
            try scopes.require(definition.body, in: scope, at: "operators[\(id.ordinal)]")
        }
    }
}
