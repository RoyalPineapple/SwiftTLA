import SwiftTLA
/// Decides which Int initializers report their evaluation failures in the rendered module,
/// and spells the integer forms the renderer and the configured Int64 view share.
package enum InitialIntFailureObservation {
    /// An Int initializer whose checked additions the rendered module observes.
    private struct AdditionTree {
        /// The checked additions it evaluates.
        let sites: Int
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
    private static func addition(_ expression: IRExpr,
                                 variables: [VariableID: String],
                                 binders: [BinderID: String], enums: CompiledEnums = .init()) -> AdditionTree? {
        var pending = [expression]
        var leaves = 0
        var sites = 0
        while let node = pending.popLast() {
            switch node.operation {
            case .add:
                // Rendered expressions can precede type resolution; the accepted rule checks Int operands.
                guard node.resultType == .int || node.resultType == .unknown,
                      node.children.count == 2 else { return nil }
                sites += 1
                pending.append(node.children[1])
                pending.append(node.children[0])
            case .convert:
                guard let read = enums.integerProjectionInput(node) else { return nil }
                pending.append(read)
            case .stateVariable(let id):
                guard node.children.isEmpty, variables[id] != nil else { return nil }
                leaves += 1
            case .boundValue(let id):
                guard node.children.isEmpty, binders[id] != nil else { return nil }
                leaves += 1
            case .value(.integer):
                guard node.children.isEmpty else { return nil }
                leaves += 1
            default: return nil
            }
        }
        guard leaves == sites + 1, sites > 0 else { return nil }
        return .init(sites: sites)
    }

    private static func initialIsInt(_ variable: CompiledVariableLayout) -> Bool {
        variable.resolvedValueType.map { $0 == .int } ?? (variable.generatedSwiftType == "Int")
    }

    static func initialIntStatePredicate(named name: String) -> String {
        let small = "(\(name) >= \(checkedIntegerLiteral(Int(Int32.min))) /\\ \(name) <= \(checkedIntegerLiteral(Int(Int32.max))))"
        let allowed = "\(name) \\in \(checkedIntegerLiteral(.min))..\(checkedIntegerLiteral(.max))"
        return "(IF \(small) THEN TRUE ELSE \(allowed))"
    }

    /// Whether the module observes this Int initializer's evaluation failures.
    static func observesInitialInt(_ initialization: CompiledVariableInitialization,
                                   named name: String, layout: DeclTable) -> Bool {
        let variables = Dictionary(uniqueKeysWithValues: layout.variables.map {
            ($0.id, $0.formalName)
        })
        switch initialization {
        case .value(let expression):
            guard expression.resultType == .int ||
                    (expression.resultType == .unknown && layout.variables.contains {
                        $0.formalName == name && initialIsInt($0)
                    }) else { return false }
            switch expression.operation {
            case .stateVariable(let id) where expression.children.isEmpty:
                return variables[id] != nil
            case .add:
                return addition(expression, variables: variables, binders: [:]) != nil
            default: return false
            }
        case .memberOf(let root):
            guard root.resultType == .set(.int) ||
                    (root.resultType == .unknown && layout.variables.contains {
                        $0.formalName == name && initialIsInt($0)
                    }) else { return false }
            return initialIntDomain(root, layout: layout, variables: variables) != nil
        }
    }

    private static func initialIntDomain(_ root: IRExpr, layout: DeclTable,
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
                values.append(.init(sites: 0))
                continue
            case (.value(.integer), .int) where node.children.isEmpty:
                values.append(.init(sites: 0))
                continue
            case (.stateVariable(let id), .int) where node.children.isEmpty:
                guard let variable = layout.variables.first(where: { $0.id == id }),
                      node.resultType == .int || initialIsInt(variable),
                      variables[id] != nil else { return nil }
                values.append(.init(sites: 0))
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
            switch node.operation {
            case .equal, .integerRange, .setLiteral, .ifThenElse: break
            default: return nil
            }
            values.append(.init(sites: children.reduce(0) { $0 + $1.sites }))
        }
        return values.count == 1 ? values[0] : nil
    }

    static func required(_ behavior: CompiledBehavior, layout: DeclTable) -> (selected: Bool, events: Bool) {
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
                          observesInitialInt(.value(expression), named: variable.formalName,
                            layout: layout) else { return (false, false) }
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
                hasAddition = hasAddition || tree.sites > 0
            }
        }
        return (hasAddition && deterministic && resolvedTypes, hasAddition)
    }
}
