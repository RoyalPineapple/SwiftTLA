/// Decides which Int initializers report their evaluation failures in the rendered module,
/// and spells the integer forms the renderer and the configured Int64 view share.
package enum InitialIntFailureObservation {
    private struct AdditionSite {
        let guardText: String
        let operands: String
    }

    private struct AdditionTree {
        let value: String
        let sites: [AdditionSite]
        var usesLazyBranches = false

        var defined: String {
            let guards = sites.map(\.guardText)
            if guards.count == 1 && !usesLazyBranches { return guards[0] }
            var result = "TRUE"
            for guard_ in guards.reversed() { result = "(IF \(guard_) THEN \(result) ELSE FALSE)" }
            return result
        }
    }

    static func checkedIntegerLiteral(_ value: Int) -> String {
        let radix = 1_000_000_000
        guard value.magnitude > UInt(radix) else { return String(value) }
        let digits = Array(String(value.magnitude))
        var firstCount = (digits.count - 1) % 9 + 1
        // The renderer stops at the radix itself, so its leading chunk can have ten digits.
        if firstCount == 1, digits.starts(with: Array(String(radix))) {
            firstCount += 9
        }
        let negative = value < 0
        var result = (negative ? "-" : "") + String(digits[..<firstCount])
        for start in stride(from: firstCount, to: digits.count, by: 9) {
            let remainder = Int(String(digits[start..<(start + 9)]))!
            result = "(\(result) * \(radix) \(negative && remainder != 0 ? "-" : "+") \(remainder))"
        }
        return result
    }

    // shortcut: only direct scalar addition trees are checked here; extend to other expression forms with their output rules.
    private static func addition(_ expression: CompiledExpression,
                                 variables: [VariableID: String],
                                 binders: [BinderID: String], enums: CompiledEnums = .init()) -> AdditionTree? {
        let swiftIntMinimum = checkedIntegerLiteral(.min)
        let swiftIntMaximum = checkedIntegerLiteral(.max)
        var pending = [(expression, false)]
        var values: [String] = []
        var sites: [AdditionSite] = []
        while let (node, expanded) = pending.popLast() {
            if expanded {
                guard values.count >= 2 else { return nil }
                let rhs = values.removeLast()
                let lhs = values.removeLast()
                values.append("(\(lhs) + \(rhs))")
                let small = "(\(lhs) >= -1000000000 /\\ \(lhs) <= 1000000000 /\\ \(rhs) >= -1000000000 /\\ \(rhs) <= 1000000000)"
                let exact = "(IF \(rhs) > 0 THEN \(lhs) <= \(swiftIntMaximum) - (\(rhs)) "
                    + "ELSE IF \(rhs) < 0 THEN \(lhs) >= \(swiftIntMinimum) - (\(rhs)) ELSE TRUE)"
                sites.append(.init(guardText: "(IF \(small) THEN TRUE ELSE \(exact))",
                    operands: "<<\(lhs), \(rhs)>>"))
                continue
            }
            switch node.operation {
            case .add:
                // Rendered expressions can precede type resolution; the accepted rule checks Int operands.
                guard node.resultType == .int || node.resultType == .unknown,
                      node.children.count == 2 else { return nil }
                pending.append((node, true))
                pending.append((node.children[1], false))
                pending.append((node.children[0], false))
            case .convert:
                guard let read = enums.integerProjectionInput(node) else { return nil }
                pending.append((read, false))
            case .stateVariable(let id):
                guard node.children.isEmpty, let name = variables[id] else { return nil }
                values.append(name)
            case .boundValue(let id):
                guard node.children.isEmpty, let name = binders[id] else { return nil }
                values.append(name)
            case .value(.integer(let value)):
                guard node.children.isEmpty else { return nil }
                values.append(checkedIntegerLiteral(value))
            default: return nil
            }
        }
        guard values.count == 1, !sites.isEmpty else { return nil }
        return .init(value: values[0], sites: sites)
    }

    private static func initialIsInt(_ variable: CompiledVariableLayout) -> Bool {
        variable.resolvedValueType.map { $0 == .int } ?? (variable.generatedSwiftType == "Int")
    }

    static func initialIntStatePredicate(named name: String) -> String {
        let small = "(\(name) >= \(checkedIntegerLiteral(Int(Int32.min))) /\\ \(name) <= \(checkedIntegerLiteral(Int(Int32.max))))"
        let allowed = "\(name) \\in \(checkedIntegerLiteral(.min))..\(checkedIntegerLiteral(.max))"
        return "(IF \(small) THEN TRUE ELSE \(allowed))"
    }

    static func initialIntPredicate(_ initialization: CompiledVariableInitialization,
                                    named name: String, layout: CompiledLayout) -> String? {
        let variables = Dictionary(uniqueKeysWithValues: layout.variables.map {
            ($0.id, $0.formalName)
        })
        switch initialization {
        case .value(let expression):
            guard expression.resultType == .int ||
                    (expression.resultType == .unknown && layout.variables.contains {
                        $0.formalName == name && initialIsInt($0)
                    }) else { return nil }
            switch expression.operation {
            case .stateVariable(let id) where expression.children.isEmpty:
                return variables[id].map { "\(name) = \($0)" }
            case .add:
                guard let tree = addition(expression, variables: variables, binders: [:]) else { return nil }
                return "(IF \(tree.defined) THEN \(name) = \(tree.value) ELSE FALSE)"
            default: return nil
            }
        case .memberOf(let root):
            guard root.resultType == .set(.int) ||
                    (root.resultType == .unknown && layout.variables.contains {
                        $0.formalName == name && initialIsInt($0)
                    }) else { return nil }
            guard let tree = initialIntDomain(root, layout: layout, variables: variables) else { return nil }
            let predicate = "\(name) \\in \(tree.value)"
            return tree.sites.isEmpty ? predicate : "(IF \(tree.defined) THEN \(predicate) ELSE FALSE)"
        }
    }

    private static func initialIntDomain(_ root: CompiledExpression, layout: CompiledLayout,
                                         variables: [VariableID: String],
                                         binders: [BinderID: String] = [:]) -> AdditionTree? {
        // shortcut: other child operations and domain types still need independent outcome rules.
        var pending = [(root, CompiledValueType.set(.int), false)]
        var values: [AdditionTree] = []
        while let (node, type, expanded) = pending.popLast() {
            guard node.resultType == type || node.resultType == .unknown else { return nil }
            let types: [CompiledValueType]
            switch (node.operation, type) {
            case (.integerSet, .set(.int)) where node.children.isEmpty:
                values.append(.init(value: "Int", sites: []))
                continue
            case (.value(.integer(let integer)), .int) where node.children.isEmpty:
                values.append(.init(value: checkedIntegerLiteral(integer), sites: []))
                continue
            case (.stateVariable(let id), .int) where node.children.isEmpty:
                guard let variable = layout.variables.first(where: { $0.id == id }),
                      node.resultType == .int || initialIsInt(variable),
                      let name = variables[id] else { return nil }
                values.append(.init(value: name, sites: []))
                continue
            case (.add, .int):
                guard let tree = addition(node, variables: variables, binders: binders) else { return nil }
                values.append(tree)
                continue
            case (.equal, .bool), (.integerRange, .set(.int)):
                guard node.children.count == 2 else { return nil }
                types = [.int, .int]
            case (.setLiteral, .set(.int)): types = node.children.map { _ in .int }
            case (.ifThenElse, .set(.int)) where node.children.count == 3:
                types = [.bool, .set(.int), .set(.int)]
            default: return nil
            }
            if !expanded {
                pending.append((node, type, true))
                pending.append(contentsOf: zip(node.children, types).reversed().map { ($0.0, $0.1, false) })
                continue
            }
            guard values.count >= types.count else { return nil }
            let children = Array(values.suffix(types.count))
            values.removeLast(types.count)
            var sites = children.flatMap(\.sites)
            var usesLazyBranches = children.contains { $0.usesLazyBranches }
            let value: String
            switch node.operation {
            case .equal: value = "(\(children[0].value) = \(children[1].value))"
            case .integerRange: value = "\(children[0].value)..\(children[1].value)"
            case .setLiteral: value = "{\(children.map(\.value).sorted().joined(separator: ", "))}"
            case .ifThenElse:
                let condition = children[0].value
                value = "(IF \(condition) THEN \(children[1].value) ELSE \(children[2].value))"
                usesLazyBranches = true
                sites = children[0].sites + children[1].sites.map {
                    .init(guardText: "(IF \(condition) THEN \($0.guardText) ELSE TRUE)", operands: $0.operands)
                } + children[2].sites.map {
                    .init(guardText: "(IF \(condition) THEN TRUE ELSE \($0.guardText))", operands: $0.operands)
                }
            default: return nil
            }
            values.append(.init(value: value, sites: sites, usesLazyBranches: usesLazyBranches))
        }
        return values.count == 1 ? values[0] : nil
    }

    static func required(_ behavior: CompiledBehavior, layout: CompiledLayout) -> (selected: Bool, events: Bool) {
        guard layout.parameters.isEmpty, behavior.initialInvariant == nil,
              !behavior.initializations.isEmpty,
              behavior.initializations.count == layout.variables.count else { return (false, false) }
        let variables = Dictionary(uniqueKeysWithValues: layout.variables.map { ($0.id, $0) })
        let names = Dictionary(uniqueKeysWithValues: layout.variables.map { ($0.id, $0.formalName) })
        var hasAddition = false
        var deterministic = true
        var resolvedTypes = true
        for initialization in behavior.initializations {
            guard let variable = variables[initialization.variable] else { return (false, false) }
            switch initialization.initialization {
            case .value(let expression):
                switch expression.operation {
                case .value(.integer):
                    guard initialIsInt(variable),
                          expression.resultType == .int || expression.resultType == .unknown,
                          expression.children.isEmpty else { return (false, false) }
                    resolvedTypes = resolvedTypes && expression.resultType == .int
                case .controlLocation(let id):
                    guard variable.declaration.origin == .programCounter,
                          expression.resultType == .controlLocation || expression.resultType == .unknown,
                          expression.children.isEmpty, layout.controlLocation(id) != nil else { return (false, false) }
                    resolvedTypes = resolvedTypes && expression.resultType == .controlLocation
                case .stateVariable, .add:
                    guard initialIsInt(variable),
                          expression.resultType == .int || expression.resultType == .unknown,
                          initialIntPredicate(.value(expression), named: variable.formalName,
                            layout: layout) != nil else { return (false, false) }
                    resolvedTypes = resolvedTypes && expression.resultType == .int
                    if case .add = expression.operation { hasAddition = true }
                default: return (false, false)
                }
            case .memberOf(let domain):
                deterministic = false
                guard initialIsInt(variable),
                      domain.resultType == .set(.int) || domain.resultType == .unknown,
                      let tree = initialIntDomain(domain, layout: layout, variables: names, binders: [:])
                else { return (false, false) }
                hasAddition = hasAddition || !tree.sites.isEmpty
            }
        }
        return (hasAddition && deterministic && resolvedTypes, hasAddition)
    }
}
