/// The local (LET) operators that the export writes where the author declared them.
struct LocalDefinitionPlacement: Sendable, Equatable {
    /// For each function, the local functions written in a LET at the top of its definition, by ordinal.
    var locals: [ResolvedFunctionID: [ResolvedFunctionID]] = [:]
    /// For each local function written in place, the binder of its declaring function that each captured value
    /// is read from. The lifted form took these values as the last parameters; the LET reads them by name.
    var captures: [ResolvedFunctionID: [BinderID]] = [:]
    /// The locals in place that call themselves; their LET declares them `RECURSIVE`.
    var recursive: Set<ResolvedFunctionID> = []
}

extension CompiledProgram {
    /// Which local operators the export writes as a LET at the top of the definition that declares them.
    ///
    /// The lifted form `Local(n, c) == B` with calls `Local(a, c)` becomes `Owner(c, ...) == LET Local(n) == B' IN ...`,
    /// where `B'` reads the owner's binder `c` wherever `B` read the captured parameter. That is the same operator
    /// applied to the same values when all of the following hold; otherwise the function stays lifted:
    /// - It has the author's local name, and no other function has that name (no merged definition).
    /// - The owner is the one function that calls it, its definition text holds the LET, and it is itself an
    ///   instance of an author's definition or local operator without callbacks. No root expression, other
    ///   function calls it, so every call is inside the LET's scope (the renderer refuses any other call as a
    ///   compiler defect). The local may call itself (`LET RECURSIVE`); a local that is reached again through
    ///   another function (mutual recursion) stays lifted.
    /// - Every call from the owner passes the same captured values, and each is a parameter of the owner, so it
    ///   is in scope at the top of the owner's definition; a call of the local to itself passes its own captured
    ///   parameters unchanged. A value bound inside the owner's body cannot be captured.
    /// - It reads no state, or it reads the state by name (a function that takes the state as parameters
    ///   stays lifted).
    /// Every name in the LET is free there: the local name is free in the whole export, and the lowerer named
    /// the local's binders apart from every binder in scope where the author wrote the LET, which include the
    /// owner's parameters.
    func localDefinitionPlacement(_ exported: ExportedFunctions) -> LocalDefinitionPlacement {
        var placement = LocalDefinitionPlacement()
        // A local that calls an operator parameter of its owner is always in the owner's LET, where the parameter is
        // in scope (`OperatorParameterExport`).
        for (id, owner) in operatorParameters?.owners.sorted(by: { $0.key.ordinal < $1.key.ordinal }) ?? [] {
            placement.locals[owner, default: []].append(id)
            placement.captures[id] = operatorParameters?.capturedBinders[id] ?? []
            if Self.calls(in: [self[id].body]).contains(where: { $0.operation == .call(id) }) { placement.recursive.insert(id) }
        }
        guard !localFunctionScopes.isEmpty else { return placement }
        var callers: [ResolvedFunctionID: Set<ResolvedFunctionID>] = [:]
        var capturedArguments: [ResolvedFunctionID: [ResolvedFunctionID: Set<[CompiledExpression]>]] = [:]
        var callees: [ResolvedFunctionID: Set<ResolvedFunctionID>] = [:]
        for index in functions.indices {
            let caller = ResolvedFunctionID(ordinal: index)
            for call in Self.calls(in: [self[caller].body] + (self[caller].domainGuard.map { [$0] } ?? [])) {
                guard case .call(let callee) = call.operation else { continue }
                callers[callee, default: []].insert(caller)
                callees[caller, default: []].insert(callee)
                if let scope = localFunctionScopes[callee] {
                    capturedArguments[callee, default: [:]][caller, default: []]
                        .insert(Array(call.children.suffix(scope.capturedParameterCount)))
                }
            }
        }
        let calledFromRoots = Set(Self.calls(in: rootExpressions).compactMap { call -> ResolvedFunctionID? in
            guard case .call(let id) = call.operation else { return nil }
            return id
        })
        var nameCounts: [String: Int] = [:]
        for name in exported.names.values { nameCounts[name, default: 0] += 1 }
        let owners = Set(authoredFunctionNames.keys).union(localFunctionNames.keys)
        let readingByName = functionsReadingStateByName
        func reaches(_ target: ResolvedFunctionID, from start: ResolvedFunctionID) -> Bool {
            var pending = Array(callees[start] ?? [])
            var visited: Set<ResolvedFunctionID> = []
            while let current = pending.popLast() {
                if current == target { return true }
                if visited.insert(current).inserted { pending += callees[current] ?? [] }
            }
            return false
        }
        for (id, scope) in localFunctionScopes.sorted(by: { $0.key.ordinal < $1.key.ordinal }) {
            guard let name = exported.names[id], name == localFunctionNames[id], nameCounts[name] == 1,
                  !exported.withoutDefinition.contains(id), !calledFromRoots.contains(id),
                  let calling = callers[id]?.subtracting([id]), calling.count == 1, let owner = calling.first,
                  scope.declaringFunctions.contains(owner), owners.contains(owner),
                  !exported.withoutDefinition.contains(owner),
                  !(callees[id] ?? []).subtracting([id]).contains(where: { reaches(id, from: $0) }),
                  readingByName.contains(id) || !readsState(id),
                  let arguments = capturedArguments[id]?[owner], arguments.count == 1, let captured = arguments.first
            else { continue }
            let ownCaptures = self[id].parameters.suffix(scope.capturedParameterCount).map(\.binder)
            if let selfCalls = capturedArguments[id]?[id], !selfCalls.allSatisfy({ arguments in
                arguments.map { argument -> BinderID? in
                    guard argument.children.isEmpty, case .boundValue(let binder) = argument.operation else { return nil }
                    return binder
                } == ownCaptures
            }) { continue }
            let ownerParameters = Set(self[owner].parameters.map(\.binder))
            let binders = captured.compactMap { argument -> BinderID? in
                guard argument.children.isEmpty, case .boundValue(let binder) = argument.operation,
                      ownerParameters.contains(binder) else { return nil }
                return binder
            }
            guard binders.count == captured.count else { continue }
            placement.locals[owner, default: []].append(id)
            placement.captures[id] = binders
            if callers[id]?.contains(id) == true { placement.recursive.insert(id) }
        }
        return placement
    }

    /// Whether the function reads a state variable, itself or through a function it calls.
    func readsState(_ id: ResolvedFunctionID) -> Bool {
        var pending = [self[id].body] + (self[id].domainGuard.map { [$0] } ?? [])
        var visited: Set<CompiledExpression> = []
        var visitedFunctions: Set<ResolvedFunctionID> = [id]
        while let expression = pending.popLast() {
            guard visited.insert(expression).inserted else { continue }
            switch expression.operation {
            case .stateVariable: return true
            case .call(let callee) where visitedFunctions.insert(callee).inserted:
                pending.append(self[callee].body)
                if let domainGuard = self[callee].domainGuard { pending.append(domainGuard) }
            default: break
            }
            pending += expression.children
        }
        return false
    }

    /// Every expression of the program outside the resolved functions.
    private var rootExpressions: [CompiledExpression] {
        var roots: [CompiledExpression] = []
        let collect = { (expression: CompiledExpression) -> CompiledExpression in
            roots.append(expression)
            return expression
        }
        _ = behavior.map(collect)
        _ = authoredAlgorithm?.map(collect)
        for refinement in refinements { _ = refinement.variableMappings.map { $0.map(collect) } }
        _ = generatedRefinements.map { $0.map(collect) }
        roots += formalModuleReplacements.map(\.expression)
        return roots
    }

    /// The call expressions in the given expressions, not descending into the called functions.
    private static func calls(in expressions: [CompiledExpression]) -> [CompiledExpression] {
        var pending = expressions
        var visited: Set<CompiledExpression> = []
        var calls: [CompiledExpression] = []
        while let expression = pending.popLast() {
            guard visited.insert(expression).inserted else { continue }
            if case .call = expression.operation { calls.append(expression) }
            pending += expression.children
        }
        return calls
    }
}
