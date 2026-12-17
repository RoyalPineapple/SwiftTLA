/// The declarations that hold expressions, both before checking and in the specialized program.
protocol CompiledDeclarations {
    var behavior: CompiledBehavior { get }
    var authoredAlgorithm: CompiledAuthoredPlusCalAlgorithmPlan? { get }
    var formalModuleReplacements: [CompiledFormalModuleReplacement] { get }
    var refinements: [CompiledRefinementProgram] { get }
    var generatedRefinements: [CompiledGeneratedModelRefinement] { get }
}

extension CompiledDeclarations {
    /// Visits each expression that a declaration holds, with the scope of the declaration.
    func visitDeclaredExpressions(
        observe: IRStructuralObserver,
        _ visit: (IRExpr, IRStructuralScope, IRStructuralRole) throws -> Void
    ) rethrows {
        _ = try behavior.traverse(mode: .read, observe: observe) { expression, scope, role in
            try visit(expression, scope, role)
            return expression
        }
        if let plan = authoredAlgorithm {
            _ = try plan.traverse(mode: .read, observe: observe) { expression, scope, role in
                try visit(expression, scope, role)
                return expression
            }
        }
        for replacement in formalModuleReplacements {
            try visit(replacement.expression, .init(), .replacement)
        }
        for refinement in refinements {
            let scope = IRStructuralScope(.refinement(refinement.name))
            for mapping in refinement.variableMappings {
                try visit(mapping.query.expression, scope, .refinementMapping)
            }
        }
        for refinement in generatedRefinements {
            let scope = IRStructuralScope(.refinement(refinement.instanceName))
            for parameter in refinement.parameters {
                try visit(parameter.value.expression, scope, .argument)
            }
            for mapping in refinement.state {
                try visit(mapping.value.expression, scope, .refinementMapping)
            }
        }
    }

    /// The place in the model that a diagnostic names for an owner.
    func path(of owner: IRStructuralScope.Owner) -> String {
        switch owner {
        case .program: "program"
        case .action(let id): "actions.\(behavior.actions[id.ordinal].declaration.name).body"
        case .property(let id): "properties[\(id.ordinal)]"
        case .scenario(let name): "validation.\(name)"
        case .refinement(let name): "refinements.\(name)"
        case .function(let id): "function[\(id.ordinal)]"
        case .sequential: "authoredPlusCal.sequentialSteps"
        case .process(let index): "authoredPlusCal.processes[\(index)]"
        case .procedure(let id): "authoredPlusCal.procedures[\(id.ordinal)]"
        }
    }
}

extension IRProgram: CompiledDeclarations {
    /// Visits local expression occurrences, including each function definition once when requested.
    /// Calls supply argument children; following a callee is a separate dependency policy.
    func visitExpressionRoots(
        includingFunctions: Bool = true,
        observe: IRStructuralObserver,
        _ visit: (IRExpr, IRStructuralScope, IRStructuralRole) throws -> Void
    ) rethrows {
        try visitDeclaredExpressions(observe: observe, visit)
        if includingFunctions {
            for (index, function) in functions.enumerated() {
                let scope = IRStructuralScope(.function(.init(ordinal: index))).binding(function.parameters.map(\.binder))
                try visit(function.body, scope, .functionBody)
                if let domainGuard = function.domainGuard { try visit(domainGuard, scope, .functionGuard) }
            }
        }
    }

    /// Runs a context-independent predicate once per shared expression node. When enabled,
    /// recursive calls visit each specialized definition once without skipping actual arguments.
    func containsExpression(
        in roots: [IRExpr], followingCalls: Bool = false,
        where matches: (IRExpr) throws -> Bool
    ) rethrows -> Bool {
        var pending = roots
        var visited: Set<IRExpr> = []
        var callees: Set<ResolvedFunctionID> = []
        while let expression = pending.popLast() {
            guard visited.insert(expression).inserted else { continue }
            if try matches(expression) { return true }
            if followingCalls, case .call(let id) = expression.operation, callees.insert(id).inserted {
                let function = self[id]
                pending.append(function.body)
                if let domainGuard = function.domainGuard { pending.append(domainGuard) }
            }
            expression.forEachStructuralOperand { _, child in pending.append(child) }
        }
        return false
    }

}
