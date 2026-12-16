extension StateExpr {
    private enum ReplacementTarget: Hashable {
        case variable(String)
        case processLocalFamily(String)
        case currentProcess
    }

    private struct Replacements {
        let values: [ReplacementTarget: StateExpr]
        let freeVariables: Set<String>
        let variableNames: Set<String>

        init(_ values: [ReplacementTarget: StateExpr]) {
            self.values = values
            freeVariables = Set(values.values.flatMap(\.freeVariableNames))
            variableNames = Set(values.keys.compactMap {
                guard case .variable(let name) = $0 else { return nil }
                return name
            })
        }

        func excluding(_ names: Set<String>) -> Self {
            guard !variableNames.isDisjoint(with: names) else { return self }
            return Self(values.filter { key, _ in
                guard case .variable(let name) = key else { return true }
                return !names.contains(name)
            })
        }
    }

    package static func substituteVariable(_ name: String, _ value: TLAValue, in expr: StateExpr) -> StateExpr {
        substituteVariable(name, with: .value(value), in: expr)
    }

    package static func substituteVariable(_ name: String, with replacement: StateExpr, in expr: StateExpr) -> StateExpr {
        substituteVariables([name: replacement], in: expr)
    }

    /// Substitutes free references simultaneously; inserted arguments are never revisited.
    package static func substituteVariables(_ values: [String: StateExpr], in expr: StateExpr) -> StateExpr {
        let replacements = Dictionary(uniqueKeysWithValues: values.map { (ReplacementTarget.variable($0.key), $0.value) })
        return replace(in: expr, using: Replacements(replacements))
    }

    package func replacingCurrentProcess(with replacement: StateExpr) -> StateExpr {
        Self.replace(in: self, using: Replacements([.currentProcess: replacement]))
    }

    package func replacingProcessLocalFamily(named name: String, with replacement: StateExpr) -> StateExpr {
        Self.replace(in: self, using: Replacements([.processLocalFamily(name): replacement]))
    }

    package static func substituteVariables(
        _ values: [String: StateExpr], binding parameters: [String], in body: StateExpr
    ) -> (parameters: [String], body: StateExpr) {
        let replacements = Dictionary(uniqueKeysWithValues: values.map { (ReplacementTarget.variable($0.key), $0.value) })
        return substituteUnderParameters(parameters, body: body, using: Replacements(replacements))
    }

    private static func substituteUnderParameters(_ parameters: [String], body: StateExpr, using replacements: Replacements) -> (parameters: [String], body: StateExpr) {
        // Keep malformed signatures intact for declaration validation.
        guard Set(parameters).count == parameters.count else { return (parameters, body) }
        let scoped = replacements.excluding(Set(parameters))
        guard !scoped.values.isEmpty else { return (parameters, body) }
        var renamedParameters = parameters
        var renamedBody = body
        for index in renamedParameters.indices where scoped.freeVariables.contains(renamedParameters[index]) {
            let oldName = renamedParameters[index]
            let fresh = Self.freshBoundName(oldName, avoiding: renamedBody.freeVariableNames
                .union(scoped.freeVariables).union(renamedParameters).union(scoped.variableNames))
            renamedBody = Self.substituteVariable(oldName, with: .variable(fresh), in: renamedBody)
            renamedParameters[index] = fresh
        }
        return (renamedParameters, Self.replace(in: renamedBody, using: scoped))
    }

    private static func replace(in expr: StateExpr, using replacements: Replacements) -> StateExpr {
        guard !replacements.values.isEmpty else { return expr }

        func underParameters(_ parameters: [String], body: StateExpr) -> (parameters: [String], body: StateExpr) {
            Self.substituteUnderParameters(parameters, body: body, using: replacements)
        }

        func underBinder(_ binder: String, body: StateExpr) -> (name: String, body: StateExpr) {
            let scoped = underParameters([binder], body: body)
            return (scoped.parameters[0], scoped.body)
        }

        switch expr {
        case .sourceIssue, .parameter, .checkingRegister, .checkingLevel, .checkingDiameter: return expr
        case .setCheckingRegister(let reference, let value): return .setCheckingRegister(reference, sub(value))
        case .variable(let name): return replacements.values[.variable(name)] ?? expr
        case .processLocalFamily(let name): return replacements.values[.processLocalFamily(name)] ?? expr
        case .currentProcess: return replacements.values[.currentProcess] ?? expr
        case .programCounter, .procedureStack: return expr
        case .value, .typedEmptySet, .integerSet, .stringSet, .typeParameterValues, .controlLocation: return expr
        case .enabledAction(let name, let argument): return .enabledAction(name, argument: argument.map { sub($0) })
        case .add(let l, let r): return .add(sub(l), sub(r))
        case .subtract(let l, let r): return .subtract(sub(l), sub(r))
        case .multiply(let l, let r): return .multiply(sub(l), sub(r))
        case .divide(let l, let r): return .divide(sub(l), sub(r))
        case .modulo(let l, let r): return .modulo(sub(l), sub(r))
        case .swiftQuotient(let l, let r): return .swiftQuotient(sub(l), sub(r))
        case .swiftRemainder(let l, let r): return .swiftRemainder(sub(l), sub(r))
        case .assertView(let value, let shape): return .assertView(sub(value), shape)
        case .nextState(let value): return .nextState(sub(value))
        case .stutteringStep(let value, let predicate): return .stutteringStep(sub(value), sub(predicate))
        case .negate(let x): return .negate(sub(x))
        case .integerDivide(let l, let r): return .integerDivide(sub(l), sub(r))
        case .equal(let l, let r): return .equal(sub(l), sub(r))
        case .notEqual(let l, let r): return .notEqual(sub(l), sub(r))
        case .lessThan(let l, let r): return .lessThan(sub(l), sub(r))
        case .lessOrEqual(let l, let r): return .lessOrEqual(sub(l), sub(r))
        case .greaterThan(let l, let r): return .greaterThan(sub(l), sub(r))
        case .greaterOrEqual(let l, let r): return .greaterOrEqual(sub(l), sub(r))
        case .and(let l, let r): return .and(sub(l), sub(r))
        case .or(let l, let r): return .or(sub(l), sub(r))
        case .not(let x): return .not(sub(x))
        case .ifThenElse(let c, let t, let e): return .ifThenElse(sub(c), sub(t), sub(e))
        case .setLiteral(let es): return .setLiteral(es.map(sub))
        case .in(let e, let s): return .in(sub(e), sub(s))
        case .subset(let a, let b): return .subset(sub(a), sub(b))
        case .union(let a, let b): return .union(sub(a), sub(b))
        case .intersection(let a, let b): return .intersection(sub(a), sub(b))
        case .setDifference(let a, let b): return .setDifference(sub(a), sub(b))
        case .cardinality(let s): return .cardinality(sub(s))
        case .setFilter(let set, let binder, let predicate):
            let scoped = underBinder(binder, body: predicate)
            return .setFilter(sub(set), scoped.name, scoped.body)
        case .setMap(let value, let binder, let set):
            let scoped = underBinder(binder, body: value)
            return .setMap(scoped.body, scoped.name, sub(set))
        case .powerSet(let s): return .powerSet(sub(s))
        case .sequenceSet(let s): return .sequenceSet(sub(s))
        case .unionAll(let s): return .unionAll(sub(s))
        case .integerRange(let lower, let upper): return .integerRange(sub(lower), sub(upper))
        case .tupleLiteral(let es): return .tupleLiteral(es.map(sub))
        case .tupleAccess(let t, let i): return .tupleAccess(sub(t), i)
        case .tupleDynamicAccess(let tuple, let index): return .tupleDynamicAccess(sub(tuple), sub(index))
        case .tupleLength(let t): return .tupleLength(sub(t))
        case .tupleAppend(let t, let e): return .tupleAppend(sub(t), sub(e))
        case .tupleHead(let t): return .tupleHead(sub(t))
        case .tupleTail(let t): return .tupleTail(sub(t))
        case .tupleConcatenate(let a, let b): return .tupleConcatenate(sub(a), sub(b))
        case .tupleRemoving(let tuple, let index): return .tupleRemoving(sub(tuple), sub(index))
        case .tuplePrefix(let tuple, let length): return .tuplePrefix(sub(tuple), sub(length))
        case .tupleReplacing(let tuple, let index, let value): return .tupleReplacing(sub(tuple), sub(index), sub(value))
        case .tupleSwapping(let tuple, let first, let second): return .tupleSwapping(sub(tuple), sub(first), sub(second))
        case .sequenceSelect(let sequence, let binder, let predicate):
            let scoped = underBinder(binder, body: predicate)
            return .sequenceSelect(sub(sequence), scoped.name, scoped.body)
        case .recordLiteral(let record):
            return .recordLiteral(record.mapValues(sub))
        case .recordAccess(let r, let f): return .recordAccess(sub(r), f)
        case .domain(let f): return .domain(sub(f))
        case .functionLiteral(let domain, let binder, let body):
            let scoped = underBinder(binder, body: body)
            return .functionLiteral(sub(domain), scoped.name, scoped.body)
        case .functionApply(let f, let x): return .functionApply(sub(f), sub(x))
        case .except(let f, let x, let e): return .except(sub(f), sub(x), sub(e))
        case .caseExpr(let ps, let fb): return .caseExpr(ps.map(sub), fb.map(sub))
        case .forAll(let set, let binder, let predicate):
            let scoped = underBinder(binder, body: predicate)
            return .forAll(sub(set), scoped.name, scoped.body)
        case .exists(let set, let binder, let predicate):
            let scoped = underBinder(binder, body: predicate)
            return .exists(sub(set), scoped.name, scoped.body)
        case .choose(let set, let binder, let predicate, let preferredType):
            let scoped = underBinder(binder, body: predicate)
            return .choose(sub(set), scoped.name, scoped.body, preferredType: preferredType)
        case .sequenceFromSet(let s): return .sequenceFromSet(sub(s))
        case .sequenceFromFunction(let function): return .sequenceFromFunction(sub(function))
        case .printT(let value): return .printT(sub(value))
        case .printReturning(let value, let result): return .printReturning(sub(value), sub(result))
        case .setSum(let f, let s): return .setSum(sub(f), sub(s))
        case .functionSet(let d, let r): return .functionSet(sub(d), sub(r))
        case .randomSubset(let count, let domain): return .randomSubset(sub(count), sub(domain))
        case .randomElement(let domain): return .randomElement(sub(domain))
        case .foldFunction(let operation, let initial, let sequence, let direction):
            let scoped = underParameters(operation.parameters, body: operation.body)
            return .foldFunction(
                FormalLambda(parameters: scoped.parameters, body: scoped.body),
                initial: sub(initial),
                sequence: sub(sequence), direction: direction
            )
        case .operatorApplication(let operation, let arguments):
            let substitutedOperator: FormalOperator
            switch operation {
            case .lambda(let lambda):
                let scoped = underParameters(lambda.parameters, body: lambda.body)
                substitutedOperator = .lambda(FormalLambda(parameters: scoped.parameters, body: scoped.body))
            case .reference:
                substitutedOperator = operation
            }
            return .operatorApplication(substitutedOperator, arguments.map { argument -> FormalCallArgument in
                switch argument {
                case .value(let value): return .value(sub(value))
                case .operator(.reference(let name, let arity)):
                    return .operator(.reference(name, arity: arity))
                case .operator(.lambda(let lambda)):
                    let scoped = underParameters(lambda.parameters, body: lambda.body)
                    return .operator(.lambda(FormalLambda(parameters: scoped.parameters, body: scoped.body)))
                }
            })
        case .recursiveCall(let n, let a): return .recursiveCall(n, a.map(sub))
        case .letValue(let binder, let value, let body), .swiftLetValue(let binder, let value, let body):
            let scoped = underBinder(binder, body: body)
            let initializer = sub(value)
            return expr.isSwiftLetValue
                ? .swiftLetValue(scoped.name, initializer, scoped.body) : .letValue(scoped.name, initializer, scoped.body)
        case .variantSwitch(let subject, let arms):
            return .variantSwitch(sub(subject), arms.map { arm in
                let scoped = underParameters(arm.bindings.compactMap { $0 }, body: arm.body)
                var names = scoped.parameters.makeIterator()
                return StateVariantArm(caseName: arm.caseName, labels: arm.labels,
                    bindings: arm.bindings.map { $0 == nil ? nil : names.next() }, body: scoped.body,
                    tag: arm.tag, tagField: arm.tagField)
            })
        case .letIn(let operators, let body):
            return .letIn(
                operators.map { operation in
                    let scoped = underParameters(operation.parameters, body: operation.body)
                    return LocalOperator(
                        operation.name,
                        parameters: scoped.parameters,
                        domain: operation.domain.map(sub),
                        body: scoped.body,
                        evaluatesArgumentsEagerly: operation.evaluatesArgumentsEagerly
                    )
                },
                sub(body)
            )
        }

        func sub(_ expression: StateExpr) -> StateExpr {
            Self.replace(in: expression, using: replacements)
        }
    }

    package static func renamingRecursiveCalls(
        in expression: StateExpr,
        using rename: (String) -> String,
        lowerAnonymousLambdaApplications: Bool = false,
        lowerLocalFunctionApplications: [String: String] = [:]
    ) -> StateExpr {
        return transform(
            expression,
            using: rename,
            lowerAnonymousLambdaApplications: lowerAnonymousLambdaApplications,
            lowerLocalFunctionApplications: lowerLocalFunctionApplications
        )
    }

    private static func transform(
        _ expression: StateExpr,
        using rename: (String) -> String,
        lowerAnonymousLambdaApplications: Bool = false,
        lowerLocalFunctionApplications: [String: String] = [:]
    ) -> StateExpr {
        var activeLocalFunctionApplications = lowerLocalFunctionApplications
        func visitUnderBindings(_ names: Set<String>, _ expression: StateExpr) -> StateExpr {
            let outerApplications = activeLocalFunctionApplications
            activeLocalFunctionApplications = outerApplications.filter { !names.contains($0.key) }
            let transformed = visit(expression)
            activeLocalFunctionApplications = outerApplications
            return transformed
        }
        func visit(_ expression: StateExpr) -> StateExpr {
            switch expression {
            case .typeParameterValues, .typedEmptySet: return expression
            case .sourceIssue, .value, .integerSet, .stringSet, .variable, .parameter, .checkingRegister, .checkingLevel, .checkingDiameter, .processLocalFamily, .currentProcess, .programCounter, .procedureStack, .controlLocation: return expression
            case .enabledAction(let name, let argument): return .enabledAction(name, argument: argument.map(visit))
            case .setCheckingRegister(let reference, let value): return .setCheckingRegister(reference, visit(value))
            case .add(let a, let b): return .add(visit(a), visit(b))
            case .subtract(let a, let b): return .subtract(visit(a), visit(b))
            case .multiply(let a, let b): return .multiply(visit(a), visit(b))
            case .divide(let a, let b): return .divide(visit(a), visit(b))
            case .modulo(let a, let b): return .modulo(visit(a), visit(b))
            case .swiftQuotient(let a, let b): return .swiftQuotient(visit(a), visit(b))
            case .swiftRemainder(let a, let b): return .swiftRemainder(visit(a), visit(b))
            case .assertView(let value, let shape): return .assertView(visit(value), shape)
            case .nextState(let value): return .nextState(visit(value))
            case .stutteringStep(let value, let predicate): return .stutteringStep(visit(value), visit(predicate))
            case .negate(let value): return .negate(visit(value))
            case .integerDivide(let a, let b): return .integerDivide(visit(a), visit(b))
            case .equal(let a, let b): return .equal(visit(a), visit(b))
            case .notEqual(let a, let b): return .notEqual(visit(a), visit(b))
            case .lessThan(let a, let b): return .lessThan(visit(a), visit(b))
            case .lessOrEqual(let a, let b): return .lessOrEqual(visit(a), visit(b))
            case .greaterThan(let a, let b): return .greaterThan(visit(a), visit(b))
            case .greaterOrEqual(let a, let b): return .greaterOrEqual(visit(a), visit(b))
            case .and(let a, let b): return .and(visit(a), visit(b))
            case .or(let a, let b): return .or(visit(a), visit(b))
            case .not(let value): return .not(visit(value))
            case .ifThenElse(let c, let t, let e): return .ifThenElse(visit(c), visit(t), visit(e))
            case .setLiteral(let values): return .setLiteral(values.map(visit))
            case .in(let value, let set): return .in(visit(value), visit(set))
            case .subset(let a, let b): return .subset(visit(a), visit(b))
            case .union(let a, let b): return .union(visit(a), visit(b))
            case .intersection(let a, let b): return .intersection(visit(a), visit(b))
            case .setDifference(let a, let b): return .setDifference(visit(a), visit(b))
            case .cardinality(let value): return .cardinality(visit(value))
            case .setFilter(let set, let name, let body): return .setFilter(visit(set), name, visitUnderBindings([name], body))
            case .setMap(let value, let name, let set): return .setMap(visitUnderBindings([name], value), name, visit(set))
            case .powerSet(let value): return .powerSet(visit(value))
            case .sequenceSet(let value): return .sequenceSet(visit(value))
            case .unionAll(let value): return .unionAll(visit(value))
            case .integerRange(let lower, let upper): return .integerRange(visit(lower), visit(upper))
            case .tupleLiteral(let values): return .tupleLiteral(values.map(visit))
            case .tupleAccess(let value, let index): return .tupleAccess(visit(value), index)
            case .tupleDynamicAccess(let value, let index): return .tupleDynamicAccess(visit(value), visit(index))
            case .tupleLength(let value): return .tupleLength(visit(value))
            case .tupleAppend(let tuple, let value): return .tupleAppend(visit(tuple), visit(value))
            case .tupleHead(let value): return .tupleHead(visit(value))
            case .tupleTail(let value): return .tupleTail(visit(value))
            case .tupleConcatenate(let a, let b): return .tupleConcatenate(visit(a), visit(b))
            case .tupleRemoving(let tuple, let index): return .tupleRemoving(visit(tuple), visit(index))
            case .tuplePrefix(let tuple, let length): return .tuplePrefix(visit(tuple), visit(length))
            case .tupleReplacing(let tuple, let index, let value): return .tupleReplacing(visit(tuple), visit(index), visit(value))
            case .tupleSwapping(let tuple, let first, let second): return .tupleSwapping(visit(tuple), visit(first), visit(second))
            case .sequenceSelect(let sequence, let binder, let predicate):
                return .sequenceSelect(visit(sequence), binder, visitUnderBindings([binder], predicate))
            case .recordLiteral(let record):
                return .recordLiteral(record.mapValues(visit))
            case .recordAccess(let value, let field): return .recordAccess(visit(value), field)
            case .domain(let value): return .domain(visit(value))
            case .functionLiteral(let domain, let name, let body): return .functionLiteral(visit(domain), name, visitUnderBindings([name], body))
            case .functionApply(.variable(let name), let value):
                if let localName = activeLocalFunctionApplications[name] {
                    return .recursiveCall(localName, [visit(value)])
                }
                return .functionApply(.variable(name), visit(value))
            case .functionApply(let function, let value): return .functionApply(visit(function), visit(value))
            case .except(let function, let value, let update): return .except(visit(function), visit(value), visit(update))
            case .caseExpr(let pairs, let fallback): return .caseExpr(pairs.map(visit), fallback.map(visit))
            case .forAll(let set, let name, let body): return .forAll(visit(set), name, visitUnderBindings([name], body))
            case .exists(let set, let name, let body): return .exists(visit(set), name, visitUnderBindings([name], body))
            case .choose(let set, let name, let body, let preferredType):
                return .choose(visit(set), name, visitUnderBindings([name], body), preferredType: preferredType)
            case .sequenceFromSet(let value): return .sequenceFromSet(visit(value))
            case .sequenceFromFunction(let function): return .sequenceFromFunction(visit(function))
            case .printT(let value): return .printT(visit(value))
            case .printReturning(let value, let result): return .printReturning(visit(value), visit(result))
            case .setSum(let function, let set): return .setSum(visit(function), visit(set))
            case .functionSet(let domain, let range): return .functionSet(visit(domain), visit(range))
            case .randomSubset(let count, let domain): return .randomSubset(visit(count), visit(domain))
            case .randomElement(let domain): return .randomElement(visit(domain))
            case .foldFunction(let operation, let initial, let sequence, let direction):
                return .foldFunction(
                    FormalLambda(parameters: operation.parameters, body: visitUnderBindings(Set(operation.parameters), operation.body)),
                    initial: visit(initial),
                    sequence: visit(sequence), direction: direction
                )
            case .operatorApplication(let operation, let arguments):
                let renamedOperator: FormalOperator
                switch operation {
                case .lambda(let lambda):
                    renamedOperator = .lambda(FormalLambda(
                        parameters: lambda.parameters,
                        body: visitUnderBindings(Set(lambda.parameters), lambda.body)
                    ))
                case .reference(let name, let arity):
                    renamedOperator = .reference(rename(name), arity: arity)
                }
                let renamedArguments = arguments.map { argument -> FormalCallArgument in
                    switch argument {
                    case .value(let value): return .value(visit(value))
                    case .operator(.reference(let name, let arity)):
                        return .operator(.reference(rename(name), arity: arity))
                    case .operator(.lambda(let lambda)):
                        return .operator(.lambda(FormalLambda(
                            parameters: lambda.parameters,
                            body: visitUnderBindings(Set(lambda.parameters), lambda.body)
                        )))
                    }
                }
                if lowerAnonymousLambdaApplications,
                   case .lambda(let lambda) = renamedOperator,
                   lambda.sourceIssue == nil,
                   lambda.parameters.count == renamedArguments.count,
                   renamedArguments.allSatisfy({
                       if case .value = $0 { return true }
                       return false
                   }) {
                    let arguments = zip(lambda.parameters, renamedArguments).reduce(into: [String: StateExpr]()) { values, binding in
                        if case .value(let argument) = binding.1 { values[binding.0] = argument }
                    }
                    return Self.substituteVariables(arguments, in: lambda.body)
                }
                return .operatorApplication(renamedOperator, renamedArguments)
            case .recursiveCall(let name, let arguments): return .recursiveCall(rename(name), arguments.map(visit))
            case .letValue(let name, let value, let body), .swiftLetValue(let name, let value, let body):
                let initializer = visit(value)
                let result = visitUnderBindings([name], body)
                return expression.isSwiftLetValue ? .swiftLetValue(name, initializer, result) : .letValue(name, initializer, result)
            case .variantSwitch(let subject, let arms):
                return .variantSwitch(visit(subject), arms.map { arm in
                    StateVariantArm(caseName: arm.caseName, labels: arm.labels, bindings: arm.bindings,
                        body: visitUnderBindings(Set(arm.bindings.compactMap { $0 }), arm.body),
                        tag: arm.tag, tagField: arm.tagField)
                })
            case .letIn(let operators, let body):
                let shadowed = Set(operators.map(\.name))
                let nestedApplications = activeLocalFunctionApplications.filter { !shadowed.contains($0.key) }
                let boundedOperators = Dictionary(
                    uniqueKeysWithValues: operators.compactMap { operation in
                        operation.domain == nil ? nil : (operation.name, operation.name)
                    }
                )
                let localApplications = nestedApplications.merging(boundedOperators) { _, inner in inner }
                let outerApplications = activeLocalFunctionApplications
                activeLocalFunctionApplications = nestedApplications
                let domains = operators.map { operation in operation.domain.map(visit) }
                activeLocalFunctionApplications = localApplications
                let bodies = operators.map { visitUnderBindings(Set($0.parameters), $0.body) }
                let loweredBody = visit(body)
                activeLocalFunctionApplications = outerApplications
                return .letIn(
                    zip(operators, zip(domains, bodies)).map { operation, lowered in
                        LocalOperator(
                            rename(operation.name),
                            parameters: operation.parameters,
                            domain: lowered.0,
                            body: lowered.1,
                            evaluatesArgumentsEagerly: operation.evaluatesArgumentsEagerly
                        )
                    },
                    loweredBody
                )
            }
        }
        return visit(expression)
    }
}

extension RecursiveFunc {
    package func substitutingVariables(_ values: [String: StateExpr]) -> Self {
        let scoped = StateExpr.substituteVariables(values, binding: params, in: body)
        return Self(name: name, params: scoped.parameters, body: scoped.body)
    }
}

extension FormalOperatorDefinition {
    package func substitutingVariables(_ values: [String: StateExpr]) -> Self {
        guard sourceIssue == nil else { return self }
        let valueIndices = parameters.indices.filter {
            if case .value = parameters[$0] { return true }
            return false
        }
        let valueParameters = valueIndices.map { parameters[$0].name }
        let parameterNames = Set(parameters.map(\.name))
        let scoped = StateExpr.substituteVariables(values.filter { !parameterNames.contains($0.key) },
            binding: valueParameters, in: body)
        var updatedParameters = parameters
        for (index, name) in zip(valueIndices, scoped.parameters) {
            updatedParameters[index] = .value(name)
        }
        return Self(name: name, parameters: updatedParameters, body: scoped.body,
            plusCalPhase: plusCalPhase, plusCalDependencies: plusCalDependencies,
            declaredResultType: declaredResultType, evaluatesArgumentsEagerly: evaluatesArgumentsEagerly)
    }
}
