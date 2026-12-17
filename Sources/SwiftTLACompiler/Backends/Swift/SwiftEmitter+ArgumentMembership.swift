import SwiftTLA

/// How a generated machine decides that a value is in an action's domain without building the domain.
indirect enum ArgumentMembership {
    enum Combination { case union, intersection, difference }

    /// `lower...upper`: the value is between the bounds.
    case range(lower: IRExpr, upper: IRExpr)
    /// A set no larger than the model's text, its configuration or its state: the set is built and searched.
    case members(IRExpr)
    case combined(Combination, Self, Self)
    case conditional(IRExpr, Self, Self)
    /// The value is in the base and satisfies the predicate with the binder set to the value.
    case filtered(Self, binder: BinderID, predicate: IRExpr)
    /// The set of constructor rows over the generators, outermost first. Each row recovers every binder
    /// once from the same field of the candidate. The rows may differ in their other, constant fields.
    case constructed(generators: [(binder: BinderID, domain: Self)], patterns: [IRExpr])
}

extension SwiftEmitter {
    /// The membership test for a public argument of this binding, when the domain holds an integer range
    /// under set operations that the test can follow. `nil` keeps the test that builds the domain.
    func argumentMembership(of binding: CompiledActionBinding) -> ArgumentMembership? {
        guard buildsUnboundedSet(binding.domain), let type = program.bindingTypes[binding.binder],
              binding.domain.resultType == .set(type) else { return nil }
        return argumentMembership(binding.domain, evaluatedOnce: true)
    }

    /// Whether the argument's test builds a domain that holds an integer range or another set whose size
    /// the model's text does not bound.
    func argumentCheckEnumeratesDomain(_ binding: CompiledActionBinding) -> Bool {
        if case .integerRange = binding.domain.operation { return false }
        return buildsUnboundedSet(binding.domain) && argumentMembership(of: binding) == nil
    }

    private func buildsUnboundedSet(_ domain: IRExpr) -> Bool {
        var pending = [domain]
        var functions: Set<ResolvedFunctionID> = []
        while let node = pending.popLast() {
            switch node.operation {
            case .integerRange, .powerSet, .functionSet, .sequenceSet, .integerSet, .stringSet, .typeParameterValues: return true
            case .call(let id) where functions.insert(id).inserted: pending.append(program[id].body)
            default: break
            }
            pending += node.children
        }
        return false
    }

    /// `evaluatedOnce` is true where building the domain evaluates this set exactly once, so its operands may
    /// fail as they do today. Elsewhere the domain evaluates the set once for each member of an enclosing
    /// generator, and only a set that cannot fail has the same outcome when it is evaluated for one member.
    private func argumentMembership(_ domain: IRExpr, evaluatedOnce: Bool) -> ArgumentMembership? {
        guard case .set(let element) = domain.resultType else { return nil }
        if !buildsUnboundedSet(domain) {
            return evaluatedOnce || cannotFail(domain) ? .members(domain) : nil
        }
        func nested(_ node: IRExpr) -> ArgumentMembership? {
            node.resultType == domain.resultType ? argumentMembership(node, evaluatedOnce: evaluatedOnce) : nil
        }
        switch domain.operation {
        case .integerRange:
            guard element == .int, evaluatedOnce || rangeCannotFail(domain) else { return nil }
            return .range(lower: domain.children[0], upper: domain.children[1])
        case .union, .intersection, .setDifference:
            guard let left = nested(domain.children[0]), let right = nested(domain.children[1]) else { return nil }
            let combination: ArgumentMembership.Combination = switch domain.operation {
            case .union: .union
            case .intersection: .intersection
            default: .difference
            }
            return .combined(combination, left, right)
        case .ifThenElse:
            guard evaluatedOnce || cannotFail(domain.children[0]),
                  let first = nested(domain.children[1]), let second = nested(domain.children[2]) else { return nil }
            return .conditional(domain.children[0], first, second)
        case .setFilter(let binder):
            // Building the set evaluates the predicate for every member of the base.
            guard cannotFail(domain.children[1]), let base = nested(domain.children[0]) else { return nil }
            return .filtered(base, binder: binder, predicate: domain.children[1])
        case .setMap, .unionAll:
            return constructedMembership(domain, evaluatedOnce: evaluatedOnce)
        default:
            return nil
        }
    }

    private func constructedMembership(_ domain: IRExpr, evaluatedOnce: Bool) -> ArgumentMembership? {
        var generators: [(binder: BinderID, domain: ArgumentMembership)] = []
        var types: [BinderID: CompiledValueType] = [:]
        var node = domain
        while true {
            let mapped: IRExpr
            let flattens: Bool
            if case .unionAll = node.operation { mapped = node.children[0]; flattens = true } else { mapped = node; flattens = false }
            guard case .setMap(let binder) = mapped.operation,
                  case .set(let input) = mapped.children[1].resultType,
                  let source = argumentMembership(mapped.children[1], evaluatedOnce: evaluatedOnce && generators.isEmpty)
            else { return nil }
            generators.append((binder, source))
            types[binder] = input
            node = mapped.children[0]
            if !flattens {
                guard matchingConstructorProjections([node], of: types) else { return nil }
                return .constructed(generators: generators, patterns: [node])
            }
            if case .setLiteral = node.operation {
                guard matchingConstructorProjections(node.children, of: types) else { return nil }
                return .constructed(generators: generators, patterns: node.children)
            }
        }
    }

    /// A literal set of alternatives can share one membership test for the generators only when the
    /// candidate recovers those generators in the same way for every row.
    private func matchingConstructorProjections(_ patterns: [IRExpr], of binders: [BinderID: CompiledValueType]) -> Bool {
        guard let first = patterns.first else { return false }
        var expected: [BinderID: [Int]]?
        for pattern in patterns {
            var projections: [BinderID: [Int]] = [:]
            guard pattern.resultType == first.resultType,
                  isConstructor(pattern, of: binders, projections: &projections),
                  projections.count == binders.count, expected == nil || expected == projections else { return false }
            expected = projections
        }
        return true
    }

    /// A binder of the generators, or a record or tuple whose fields are such binders, constructors and constants.
    /// A binder's field has the type of the binder's own domain, so no conversion stands between them.
    private func isConstructor(_ pattern: IRExpr, of binders: [BinderID: CompiledValueType],
                               projections: inout [BinderID: [Int]], path: [Int] = []) -> Bool {
        switch pattern.operation {
        case .boundValue(let binder) where binders[binder] != nil:
            guard projections[binder] == nil, pattern.resultType == binders[binder] else { return false }
            projections[binder] = path
            return true
        case .recordLiteral, .variantLiteral, .tupleLiteral:
            let fields: [CompiledValueType]
            switch pattern.resultType {
            case .record(let declared), .nominalRecord(_, let declared): fields = declared.map(\.type)
            case .tuple(let declared): fields = declared
            default: return false
            }
            guard fields.count == pattern.children.count else { return false }
            for (index, child) in pattern.children.enumerated() {
                guard child.resultType == fields[index],
                      isConstructor(child, of: binders, projections: &projections, path: path + [index]) else { return false }
            }
            return true
        default:
            // A constant field. A whole set of one constant needs a non-empty generator, which is not a membership test.
            return !path.isEmpty && cannotFail(pattern) && !reads(pattern, anyOf: Set(binders.keys))
        }
    }

    private func reads(_ expression: IRExpr, anyOf binders: Set<BinderID>) -> Bool {
        var pending = [expression]
        while let node = pending.popLast() {
            if case .boundValue(let binder) = node.operation, binders.contains(binder) { return true }
            pending += node.children
        }
        return false
    }

    /// `lower...upper` fails when it has more than `Int.max` members. A literal lower bound of at least one,
    /// or two literal bounds with a representable count, rules that out.
    private func rangeCannotFail(_ range: IRExpr) -> Bool {
        guard case .value(.integer(let lower)) = range.children[0].operation else { return false }
        if case .value(.integer(let upper)) = range.children[1].operation {
            return (try? SwiftTLA._nativeIntegerRangeBounds(lower, upper)) != nil || lower > upper
        }
        return lower >= 1 && cannotFail(range.children[1])
    }

    /// Reads, literals, comparisons and Boolean connectives. Arithmetic, application and membership can fail.
    private func cannotFail(_ expression: IRExpr) -> Bool {
        switch expression.operation {
        case .value, .boundValue: return true
        case .stateVariable(let id): return !needsStateProjection(id)
        case .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual, .and, .or, .not,
             .ifThenElse, .recordAccess, .tupleAccess, .recordLiteral, .variantLiteral, .tupleLiteral, .setLiteral:
            return expression.children.allSatisfy(cannotFail)
        default: return false
        }
    }

    /// The Swift test that `candidate`, a value of `type`, is in the planned domain. It evaluates the operands
    /// that building the domain evaluates once, in the same order, before it answers.
    mutating func membershipSource(_ plan: ArgumentMembership, candidate: String, type: CompiledValueType,
                                   state: String, substitutions: [BinderID: String] = [:]) throws -> String {
        func emit(_ node: IRExpr, _ scope: [BinderID: String]? = nil) throws -> String {
            try expression(node, state: state, substitutions: scope ?? substitutions, activeFunctions: [])
        }
        // Each level is its own fragment, so a deep domain does not nest the generated source.
        func closure(_ statements: [String]) -> String {
            let source = "(try { () throws -> \(nativeBoolType) in\n\(statements.joined(separator: "\n"))\n}())"
            return expressionFragments?.insert(source) ?? source
        }
        func inner(_ part: ArgumentMembership) throws -> String {
            try membershipSource(part, candidate: candidate, type: type, state: state, substitutions: substitutions)
        }
        switch plan {
        case .range(let lower, let upper):
            let bounds = "SwiftTLA._nativeIntegerRangeBounds(\(try emit(lower)), \(try emit(upper)))"
            return "(try SwiftTLA._nativeRangeContains(\(bounds), \(candidate)))"
        case .members(let domain):
            if case .set(let element) = domain.resultType,
               let members = try nominalSetElements(domain, state: state, substitutions: substitutions) {
                return try nominalMembership(domain: members, element: element, candidate: candidate, candidateType: type)
            }
            if let members = domain.literalSetMembers {
                return "SwiftTLA._nativeContains([\(try members.map { try literal($0, as: type) }.joined(separator: ", "))], \(candidate))"
            }
            return "SwiftTLA._nativeSetContains(\(try emit(domain)), \(candidate))"
        case .combined(let combination, let left, let right):
            let result = switch combination {
            case .union: "_inLeft || _inRight"
            case .intersection: "_inLeft && _inRight"
            case .difference: "_inLeft && !_inRight"
            }
            // Both operands are evaluated, as they are when the set is built.
            return closure([
                "let _inLeft: \(nativeBoolType) = \(try inner(left))",
                "let _inRight: \(nativeBoolType) = \(try inner(right))",
                "return \(result)"
            ])
        case .conditional(let condition, let first, let second):
            return closure([
                "if \(try emit(condition)) {",
                "return \(try inner(first))",
                "}",
                "return \(try inner(second))"
            ])
        case .filtered(let base, let binder, let predicate):
            let previous = nativeBinderTypes.updateValue(type, forKey: binder)
            defer { nativeBinderTypes[binder] = previous }
            var scope = substitutions
            scope[binder] = candidate
            return closure([
                "guard \(try inner(base)) else { return false }",
                "return \(try emit(predicate, scope))"
            ])
        case .constructed(let generators, let patterns):
            // Every pattern recovers the same bound field values from the candidate.
            typealias Field = (source: String, type: CompiledValueType)
            typealias Constant = (source: String, type: CompiledValueType, value: IRExpr)
            func destructure(_ pattern: IRExpr) -> (fields: [BinderID: Field], constants: [Constant]) {
                var fields: [BinderID: Field] = [:]
                var constants: [Constant] = []
                func visit(_ node: IRExpr, _ source: String) {
                    switch node.operation {
                    case .boundValue(let binder) where generators.contains(where: { $0.binder == binder }):
                        fields[binder] = (source, node.resultType)
                    case .recordLiteral, .tupleLiteral:
                        for (index, child) in node.children.enumerated() {
                            visit(child, fieldRead(source, type: node.resultType, index: index))
                        }
                    default:
                        constants.append((source, node.resultType, node))
                    }
                }
                visit(pattern, candidate)
                return (fields, constants)
            }
            let rows = patterns.map(destructure)
            guard let first = rows.first else { throw unsupported("empty argument membership pattern") }
            var previous: [BinderID: CompiledValueType?] = [:]
            defer { for (binder, type) in previous { nativeBinderTypes[binder] = type } }
            var scope = substitutions
            var statements: [String] = []
            for generator in generators {
                guard let field = first.fields[generator.binder] else { throw unsupported("argument membership binder") }
                let membership = try membershipSource(generator.domain, candidate: field.source, type: field.type,
                                                      state: state, substitutions: scope)
                statements.append("guard \(membership) else { return false }")
                let outer = nativeBinderTypes.updateValue(field.type, forKey: generator.binder)
                previous.updateValue(outer, forKey: generator.binder)
                scope[generator.binder] = field.source
            }
            func match(_ constants: [Constant]) throws -> [String] {
                try constants.map { constant in
                    let order = try crossOrdering(constant.type, constant.type)
                    let equal = closure([
                        "let _order = \(order)",
                        "let _constant = \(try emit(constant.value))",
                        "let _field = \(constant.source)",
                        "return !(_order(_field, _constant) || _order(_constant, _field))"
                    ])
                    return "guard \(equal) else { return false }"
                } + ["return true"]
            }
            if rows.count == 1 {
                statements += try match(first.constants)
            } else {
                for row in rows {
                    statements.append("if \(try closure(match(row.constants))) { return true }")
                }
                statements.append("return false")
            }
            return closure(statements)
        }
    }
}
