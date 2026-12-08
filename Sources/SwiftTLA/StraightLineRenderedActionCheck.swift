import Foundation

package enum StraightLineRenderedActionCheck {
    package struct CaptureGuard: Sendable, Equatable {
        package let name: String
        package let value: String
        package let condition: String?
    }

    private enum StructureTask {
        case action(CompiledActionExpr)
        case text(String)
    }

    private enum Task {
        case action(CompiledActionExpr)
        case value(CompiledExpression)
        case token(String)
    }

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
            return guards.count == 1 && !usesLazyBranches ? guards[0] : guards.reversed().reduce("TRUE") { result, guard_ in
                "(IF \(guard_) THEN \(result) ELSE FALSE)"
            }
        }
    }

    private struct BooleanSite {
        let guardText: String
        let operands: String
        let kind: RenderedEvaluationFailureKind
    }

    private struct BooleanTree {
        let value: String
        let sites: [BooleanSite]
        var hasDivision = false

        var defined: String? {
            guard !sites.isEmpty else { return nil }
            let defined: String = sites.reversed().reduce("TRUE") { result, site in
                "(IF \(site.guardText) THEN \(result) ELSE FALSE)"
            }
            return defined
        }

        var failures: [RenderedEvaluationFailure] {
            var preceding: [String] = []
            return sites.map { site in
                let predicate = preceding.reversed().reduce("~(\(site.guardText))") { result, guard_ in
                    "(IF \(guard_) THEN \(result) ELSE FALSE)"
                }
                preceding.append(site.guardText)
                return .init(predicate: predicate, operands: site.operands, kind: site.kind)
            }
        }
    }

    private static func divisionValue(_ expression: CompiledExpression,
                                      variables: [VariableID: String], binders: [BinderID: String],
                                      moduleName: String, reservedNames: Set<String>) -> String? {
        var pending: [Task] = [.value(expression)]
        var parts: [String] = []
        var ordinal = 0
        let occupied = reservedNames.union(variables.values).union(binders.values)
        func fresh(_ role: String) -> String {
            var name = "__\(moduleName)_\(role)\(ordinal)"
            ordinal += 1
            while occupied.contains(name) { name += "_" }
            return name
        }
        func schedule(_ tasks: [Task]) { pending.append(contentsOf: tasks.reversed()) }
        while let task = pending.popLast() {
            switch task {
            case .token(let text): parts.append(text)
            case .action: return nil
            case .value(let node):
                switch node.operation {
                case .stateVariable(let id):
                    guard let name = variables[id] else { return nil }
                    parts.append(name)
                case .boundValue(let id):
                    guard let name = binders[id] else { return nil }
                    parts.append(name)
                case .value(.integer(let value)): parts.append(checkedIntegerLiteral(value))
                case .value(.boolean(let value)): parts.append(value ? "TRUE" : "FALSE")
                case .divide, .integerDivide:
                    let lhs = fresh("dividend"), rhs = fresh("divisor")
                    schedule([.token("(LET \(lhs) == "), .value(node.children[0]),
                        .token(" IN (LET \(rhs) == "), .value(node.children[1]),
                        .token(" IN (IF \(rhs) < 0 THEN (-\(lhs)) \\div (-\(rhs)) ELSE \(lhs) \\div \(rhs))))")])
                case .not:
                    schedule([.token("(~"), .value(node.children[0]), .token(")")])
                case .ifThenElse, .and, .or:
                    let yes: Task = node.operation == .or ? .token("TRUE") : .value(node.children[1])
                    let no: Task = node.operation == .and ? .token("FALSE")
                        : .value(node.children[node.operation == .or ? 1 : 2])
                    schedule([.token("(IF "), .value(node.children[0]), .token(" THEN "), yes,
                        .token(" ELSE "), no, .token(")")])
                case .setLiteral:
                    var members: [Task] = [.token("{")]
                    for (index, child) in node.children.enumerated() {
                        if index > 0 { members.append(.token(", ")) }
                        members.append(.value(child))
                    }
                    members.append(.token("}")); schedule(members)
                case .integerRange:
                    schedule([.value(node.children[0]), .token(".."), .value(node.children[1])])
                case .domain:
                    guard node.children.count == 1 else { return nil }
                    schedule([.token("DOMAIN "), .value(node.children[0])])
                case .equal, .modulo, .in, .union:
                    let operation = node.operation == .equal ? "=" : node.operation == .modulo ? "%"
                        : node.operation == .in ? "\\in" : "\\cup"
                    schedule([.token("("), .value(node.children[0]), .token(" \(operation) "),
                        .value(node.children[1]), .token(")")])
                default: return nil
                }
            }
        }
        return parts.joined()
    }

    // Unsupported scalar and domain children remain child-rule premises.
    private static func booleanTree(_ expression: CompiledExpression,
                                    variables: [VariableID: String],
                                    binders: [BinderID: String], moduleName: String?,
                                    reservedNames: Set<String>) -> BooleanTree? {
        var pending = [(expression, false)]
        var results: [BooleanTree] = []
        while let (node, expanded) = pending.popLast() {
            if !expanded {
                let arity: Int
                switch node.operation {
                case .not, .domain: arity = 1
                case .and, .or, .equal, .modulo, .in, .integerRange, .union: arity = 2
                case .lessThan:
                    guard node.resultType == .bool, node.children.allSatisfy({ child in
                        guard child.resultType == .int, child.children.isEmpty else { return false }
                        switch child.operation {
                        case .stateVariable, .boundValue, .value(.integer): return true
                        default: return false
                        }
                    }) else { return nil }
                    arity = 2
                case .divide, .integerDivide:
                    guard node.resultType == .int else { return nil }
                    arity = 2
                case .setLiteral: arity = node.children.count
                case .ifThenElse: arity = 3
                case .stateVariable(let id):
                    guard node.children.isEmpty, let value = variables[id] else { return nil }
                    results.append(.init(value: value, sites: [])); continue
                case .boundValue(let id):
                    guard node.children.isEmpty, let value = binders[id] else { return nil }
                    results.append(.init(value: value, sites: [])); continue
                case .value(.boolean(let value)):
                    guard node.children.isEmpty else { return nil }
                    results.append(.init(value: value ? "TRUE" : "FALSE", sites: [])); continue
                case .value(.integer(let value)):
                    guard node.children.isEmpty else { return nil }
                    results.append(.init(value: checkedIntegerLiteral(value), sites: [])); continue
                default: return nil
                }
                guard node.children.count == arity else { return nil }
                pending.append((node, true))
                pending.append(contentsOf: node.children.reversed().map { ($0, false) })
                continue
            }
            let children = Array(results.suffix(node.children.count))
            guard children.count == node.children.count else { return nil }
            results.removeLast(children.count)
            let hasDivision = node.operation == .divide || node.operation == .integerDivide
                || children.contains(where: \.hasDivision)
            let dividedValue = hasDivision ? moduleName.flatMap {
                divisionValue(node, variables: variables, binders: binders,
                    moduleName: $0, reservedNames: reservedNames)
            } : nil
            guard !hasDivision || dividedValue != nil else { return nil }
            if node.operation == .setLiteral {
                results.append(.init(value: dividedValue ?? "{\(children.map(\.value).joined(separator: ", "))}",
                    sites: children.flatMap(\.sites), hasDivision: hasDivision))
                continue
            }
            let first = children[0]
            func selected(_ tree: BooleanTree, whenTrue: Bool) -> [BooleanSite] {
                tree.sites.map { site in
                    .init(guardText: whenTrue
                        ? "(IF \(first.value) THEN \(site.guardText) ELSE TRUE)"
                        : "(IF \(first.value) THEN TRUE ELSE \(site.guardText))",
                        operands: site.operands, kind: site.kind)
                }
            }
            let value: String
            let sites: [BooleanSite]
            switch node.operation {
            case .not:
                value = "(~\(first.value))"; sites = first.sites
            case .and:
                value = "(IF \(first.value) THEN \(children[1].value) ELSE FALSE)"
                sites = first.sites + selected(children[1], whenTrue: true)
            case .or:
                value = "(IF \(first.value) THEN TRUE ELSE \(children[1].value))"
                sites = first.sites + selected(children[1], whenTrue: false)
            case .ifThenElse:
                value = "(IF \(first.value) THEN \(children[1].value) ELSE \(children[2].value))"
                sites = first.sites + selected(children[1], whenTrue: true)
                    + selected(children[2], whenTrue: false)
            case .equal, .lessThan:
                let comparison = node.operation == .equal ? "=" : "<"
                value = "(\(first.value) \(comparison) \(children[1].value))"
                sites = first.sites + children[1].sites
            case .domain:
                value = "DOMAIN \(first.value)"; sites = first.sites
            case .integerRange:
                value = "\(first.value)..\(children[1].value)"
                sites = first.sites + children[1].sites
            case .union:
                value = "(\(first.value) \\cup \(children[1].value))"
                sites = first.sites + children[1].sites
            case .in:
                value = "(\(first.value) \\in \(children[1].value))"
                sites = children[1].sites + first.sites
            case .modulo:
                let divisor = children[1].value
                value = "(\(first.value) % \(divisor))"
                sites = children[1].sites + first.sites + [
                    .init(guardText: "\(divisor) # 0", operands: divisor, kind: .divisionByZero),
                    .init(guardText: "\(divisor) > 0", operands: divisor, kind: .negativeModuloDivisor)
                ]
            case .divide, .integerDivide:
                let divisor = children[1].value
                guard let dividedValue else { return nil }
                value = dividedValue
                sites = children[1].sites + first.sites + [
                    .init(guardText: "\(divisor) # 0", operands: divisor, kind: .divisionByZero),
                    .init(guardText: "(IF \(divisor) # -1 THEN TRUE ELSE \(first.value) # \(checkedIntegerLiteral(.min)))",
                        operands: "<<\(first.value), \(divisor)>>", kind: .overflow(.division))
                ]
            default: return nil
            }
            results.append(.init(value: dividedValue ?? value, sites: sites, hasDivision: hasDivision))
        }
        return results.count == 1 ? results[0] : nil
    }

    private static let tokenPattern = try? NSRegularExpression(
        pattern: #"\s+|"(?:[^"\\]|\\.)*"|==|>=|<=|\|->|/\\|\\/|\\o|\\in|\\cup|\\div|\.\.|-?[0-9]+|[A-Za-z_][A-Za-z0-9_]*'?|[(),{}\[\]+*<>%~#-]|="#)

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

    static func verifyStructure(_ action: CompiledActionExpr, rendered: String,
                                renderer: CompiledTLARenderer,
                                collectCapture: ((BinderID, CaptureGuard) -> Void)? = nil) throws {
        let names = Dictionary(uniqueKeysWithValues: renderer.layout.variables.map {
            ($0.id, $0.formalName)
        })
        func mismatch(_ actual: String = "the emitted TLA+ action body differs from that structure")
            -> CompilationDiagnostic {
            CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "tla.action.structure",
                expected: "the compiled action constructors and state-variable identities",
                actual: actual,
                nextSafeAction: "Report this TLA+ action emission failure.")
        }
        var pending: [StructureTask] = [.action(action)]
        var parts: [String] = []
        var capturedBinders: Set<BinderID> = []
        func schedule(_ tasks: [StructureTask]) { pending.append(contentsOf: tasks.reversed()) }
        while let task = pending.popLast() {
            switch task {
            case .text(let value): parts.append(value)
            case .action(let node):
                switch node {
                case .assign(let id, let value):
                    guard let name = names[id] else { throw mismatch() }
                    let assignment = "\(name)' = \(try renderer.state(value))"
                    let defined = try renderer.evaluationDefined(value)
                    parts.append(defined.map { "(IF \($0) THEN \(assignment) ELSE FALSE)" } ?? assignment)
                case .unchanged(let id):
                    guard let name = names[id] else { throw mismatch() }
                    parts.append("UNCHANGED \(name)")
                case .guard_(let condition):
                    let predicate = try renderer.guardPredicate(condition)
                    let body: String
                    if case .value(.boolean) = condition.operation {
                        body = predicate
                    } else {
                        body = "(\(predicate)) = TRUE"
                    }
                    let defined = try renderer.evaluationDefined(condition)
                    parts.append(defined.map { "(IF \($0) THEN \(body) ELSE FALSE)" } ?? body)
                case .existsAction(let binder, let domain, let body):
                    guard let name = renderer.bindings.binders[binder] else { throw mismatch() }
                    let defined = try renderer.evaluationDefined(domain)
                    if let defined { parts.append("(IF \(defined) THEN ") }
                    parts.append("(\\E \(name) \\in \(try renderer.state(domain)): ")
                    schedule([.action(body), .text(defined == nil ? ")" : ") ELSE FALSE)")])
                case .define(let binder, let value, let body):
                    guard let name = renderer.bindings.binders[binder] else { throw mismatch() }
                    let defined = try renderer.evaluationDefined(value)
                    if let defined { parts.append("(IF \(defined) THEN ") }
                    let rhs = try renderer.state(value)
                    parts.append("(LET \(name) == \(rhs) IN ")
                    if let collectCapture {
                        guard capturedBinders.insert(binder).inserted else {
                            throw mismatch("the emitted TLA+ action repeats capture binder \(binder.ordinal)")
                        }
                        collectCapture(binder, .init(name: name, value: rhs, condition: defined))
                    }
                    schedule([.action(body), .text(defined == nil ? ")" : ") ELSE FALSE)")])
                case .ifElse(let condition, let yes, let no):
                    let defined = try renderer.evaluationDefined(condition)
                    if let defined { parts.append("(IF \(defined) THEN ") }
                    parts.append("(IF \(try renderer.state(condition)) THEN (")
                    schedule([.action(yes), .text(") ELSE ("), .action(no),
                        .text(defined == nil ? "))" : ")) ELSE FALSE)")])
                case .and(let left, let right):
                    parts.append("(")
                    schedule([.action(left), .text(" /\\ "), .action(right), .text(")")])
                case .or(let left, let right):
                    parts.append("(")
                    schedule([.action(left), .text(" \\/ "), .action(right), .text(")")])
                }
            }
        }
        let candidate = parts.joined()
        if collectCapture != nil {
            guard candidate.utf8.elementsEqual(rendered.utf8) else { throw mismatch() }
        } else {
            guard candidate == rendered else { throw mismatch() }
        }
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
                let exact = "(IF \(rhs) > 0 THEN \(lhs) <= \(swiftIntMaximum) - (\(rhs)) ELSE IF \(rhs) < 0 THEN \(lhs) >= \(swiftIntMinimum) - (\(rhs)) ELSE TRUE)"
                sites.append(.init(guardText: "(IF \(small) THEN TRUE ELSE \(exact))",
                    operands: "<<\(lhs), \(rhs)>>"))
                continue
            }
            switch node.operation {
            case .add:
                // Rendered expressions can precede type resolution; the accepted rule checks Int operands.
                guard (node.resultType == .int || node.resultType == .unknown),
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

    static func requiredInitialIntFailureObservations(_ behavior: CompiledBehavior,
                                                      layout: CompiledLayout) -> (selected: Bool, events: Bool) {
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

    static func verifyInitialAdditionFailures(
        _ expression: CompiledExpression,
        after prefix: ArraySlice<(variable: VariableID, initialization: CompiledVariableInitialization)>,
        names: [VariableID: String],
        emitted: [(failure: RenderedEvaluationFailure, relation: String,
                   operandsName: String?, selection: String,
                   operationDeclaration: String?, record: String?)],
        reachedPrefixes: [(call: String, declaration: String)] = [],
        siteOrdinal: Int?,
        eventSets: [String]?,
        layout: CompiledLayout,
        binders: [BinderID: String] = [:]
    ) throws {
        func mismatch() -> CompilationDiagnostic {
            CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "tla.initialEvaluationFailures",
                expected: "the checked additions' ordered initial failure relations",
                actual: "an initial failure, operand, or prefix guard differs from its compiled expression",
                nextSafeAction: "Regenerate the TLA+ initial failure declarations.")
        }
        guard let tree = addition(expression, variables: names, binders: binders)
            ?? initialIntDomain(expression, layout: layout, variables: names, binders: binders) else {
            if case .add = expression.operation { throw mismatch() }
            return
        }
        func initialValue(_ expression: CompiledExpression) -> (value: String, defined: String?)? {
            guard expression.children.isEmpty else {
                guard let tree = addition(expression, variables: names, binders: binders) else { return nil }
                return (tree.value, tree.defined)
            }
            switch expression.operation {
            case .stateVariable(let id):
                return names[id].map { ($0, nil) }
            case .value(.integer(let value)):
                return (checkedIntegerLiteral(value), nil)
            case .controlLocation(let id):
                return layout.controlLocation(id).map {
                    (TLAValue.string($0.formalName).description, nil)
                }
            default: return nil
            }
        }
        var earlier: [(name: String, token: String, value: String, defined: String?, membership: Bool, isInt: Bool)] = []
        for prior in prefix {
            guard let name = names[prior.variable],
                  let variable = layout.variables.first(where: { $0.id == prior.variable }) else { throw mismatch() }
            let isInt = initialIsInt(variable)
            switch prior.initialization {
            case .value(let expression):
                guard let value = initialValue(expression) else { return }
                earlier.append((name, variable.formalName, value.value, value.defined, false, isInt))
            case .memberOf(let expression):
                guard let tree = initialIntDomain(expression, layout: layout,
                    variables: names, binders: binders) else { return }
                earlier.append((name, variable.formalName, tree.value, tree.sites.isEmpty ? nil : tree.defined, true, isInt))
            }
        }
        guard emitted.count == tree.sites.count,
              eventSets == nil || eventSets?.count == emitted.count else { throw mismatch() }
        let shared = tree.sites.count > 2
        guard reachedPrefixes.count == (shared ? tree.sites.count - 1 : 0) else { throw mismatch() }
        let arguments = earlier.map(\.name).joined(separator: ", ")
        let suffix = arguments.isEmpty ? "" : "(\(arguments))"
        var preceding: [String] = []
        for (index, pair) in zip(tree.sites, emitted).enumerated() {
            let (site, output) = pair
            guard case .overflow(.addition) = output.failure.kind,
                  let operandsName = output.operandsName,
                  let operation = output.operationDeclaration?.components(separatedBy: " == "),
                  operation.count == 2,
                  operation[0].hasPrefix("__SwiftTLA"),
                  operation[0].contains("OverflowOperation"),
                  operation[1] == "\"addition\"",
                  output.failure.operands == site.operands else { throw mismatch() }
            let predicate = preceding.reversed().reduce("~(\(site.guardText))") { value, guard_ in
                "(IF \(guard_) THEN \(value) ELSE FALSE)"
            }
            var relation = "(IF \(predicate) THEN \(operandsName) = \(site.operands) ELSE FALSE)"
            var selection = predicate
            let before = earlier.sorted { $0.token.utf8.lexicographicallyPrecedes($1.token.utf8) }
                .map { "[name |-> \(TLAValue.string($0.token)), value |-> \($0.name)]" }
                .joined(separator: ", ")
            let event = siteOrdinal.map { ordinal in
                "[site |-> \(ordinal), kind |-> \"integerOverflow.addition\", operands |-> \(site.operands), before |-> <<\(before)>>]"
            }
            var record = event.map { "(IF \(predicate) THEN \($0) ELSE FALSE)" }
            var events = eventSets == nil ? nil : event.map { "(IF \(predicate) THEN {\($0)} ELSE {})" }
            for prior in earlier.reversed() {
                if prior.isInt {
                    let predicate = initialIntStatePredicate(named: prior.name)
                    relation = "(IF \(predicate) THEN \(relation) ELSE FALSE)"
                    selection = "(IF \(predicate) THEN \(selection) ELSE FALSE)"
                    record = record.map { "(IF \(predicate) THEN \($0) ELSE FALSE)" }
                    events = events.map { "(IF \(predicate) THEN \($0) ELSE {})" }
                }
                if prior.membership {
                    relation = "(\\E \(prior.name) \\in \(prior.value): \(relation))"
                    selection = "(\\E \(prior.name) \\in \(prior.value): \(selection))"
                    record = nil
                    events = events.map { "UNION {\($0) : \(prior.name) \\in \(prior.value)}" }
                } else {
                    relation = "(LET \(prior.name) == \(prior.value) IN \(relation))"
                    selection = "(LET \(prior.name) == \(prior.value) IN \(selection))"
                    record = record.map { "(LET \(prior.name) == \(prior.value) IN \($0))" }
                    events = events.map { "(LET \(prior.name) == \(prior.value) IN \($0))" }
                }
                if let defined = prior.defined {
                    relation = "(IF \(defined) THEN \(relation) ELSE FALSE)"
                    selection = "(IF \(defined) THEN \(selection) ELSE FALSE)"
                    record = record.map { "(IF \(defined) THEN \($0) ELSE FALSE)" }
                    events = events.map { "(IF \(defined) THEN \($0) ELSE {})" }
                }
            }
            guard output.failure.predicate == predicate,
                  output.relation == relation, output.selection == selection,
                  output.record == record,
                  eventSets == nil || events == eventSets?[index] else {
                throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                    path: "tla.initialEvaluationFailures",
                    expected: "\(relation) and \(selection)",
                    actual: "\(output.relation) and \(output.selection)",
                    nextSafeAction: "Regenerate the TLA+ initial failure declarations.")
            }
            if shared && index < reachedPrefixes.count {
                let (call, definition) = reachedPrefixes[index]
                let name = String(call.prefix { $0 != "(" })
                let guardText = preceding.reversed().reduce(site.guardText) { value, prior in
                    "(IF \(prior) THEN \(value) ELSE FALSE)"
                }
                guard call == name + suffix, definition == "\(call) == \(guardText)" else { throw mismatch() }
                preceding = [call]
            } else {
                preceding.append(site.guardText)
            }
        }
    }

    static func verifyInitialFailureAggregate(_ module: String, predicates: [String],
                                              name: String?) throws {
        func mismatch() -> CompilationDiagnostic {
            CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "tla.initialEvaluationAggregate",
                expected: "the complete constant-level initial failure predicate",
                actual: "the emitted initial failure predicate is absent or differs",
                nextSafeAction: "Regenerate the TLA+ initial failure predicate.")
        }
        guard let name else {
            guard predicates.isEmpty else { throw mismatch() }
            return
        }
        guard name.hasPrefix("__SwiftTLAAnyInitialEvaluationFailure"),
              name.dropFirst("__SwiftTLAAnyInitialEvaluationFailure".count)
                .allSatisfy({ $0 == "_" }),
              !predicates.isEmpty else { throw mismatch() }
        let expected = "\(name) == " + predicates.map { "(\($0))" }.joined(separator: " \\/ ")
        guard module.components(separatedBy: "\n").filter({ $0.hasPrefix("\(name) == ") })
                == [expected] else { throw mismatch() }
    }

    static func verifyInitialFailureRecord(_ module: String, name: String?,
                                           predicates: [String], records: [String],
                                           required: Bool) throws {
        guard let name else {
            guard !required else { throw initialFailureRecordMismatch() }
            return
        }
        let selected = Array(zip(predicates, records)).reversed().reduce("FALSE") { rest, entry in
            "(IF \(entry.0) THEN \(entry.1) ELSE \(rest))"
        }
        let expected = "\(name) == \(selected)"
        guard !records.isEmpty, predicates.count == records.count else {
            throw initialFailureRecordMismatch()
        }
        try verifyInitialFailureRecord(module, declaration: expected)
    }

    private static func initialFailureRecordMismatch() -> CompilationDiagnostic {
        CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
            path: "tla.initialEvaluationFailureRecord",
            expected: "the selected initial failure site, kind, operands, and binding prefix",
            actual: "the emitted selected initial failure record is absent or differs",
            nextSafeAction: "Regenerate the TLA+ initial failure record.")
    }

    static func verifyInitialFailureRecord(_ module: String, declaration: String) throws {
        let name = String(declaration.prefix(while: { $0 != " " }))
        guard module.split(separator: "\n").filter({ $0.hasPrefix("\(name) == ") })
                == [Substring(declaration)] else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "tla.initialEvaluationFailureRecord",
                expected: "the selected initial failure site, kind, operands, and binding prefix",
                actual: "the emitted selected initial failure record differs",
                nextSafeAction: "Regenerate the TLA+ initial failure record.")
        }
    }

    static func verifyInitialFailureCheckBundle(_ bundle: TLAModuleBundle,
        base: TLAModuleBundle, aggregate: String, constants: [String],
        record: String? = nil) throws {
        let sourceLines = bundle.root.tla.split(separator: "\n").map(String.init)
        let stateName = sourceLines.indices.contains(2)
            ? String(sourceLines[2].dropFirst("VARIABLE ".count)) : ""
        let initName = sourceLines.indices.contains(4)
            ? String(sourceLines[4].prefix(while: { $0 != " " })) : ""
        let nextName = sourceLines.indices.contains(5)
            ? String(sourceLines[5].prefix(while: { $0 != " " })) : ""
        let statePrefix = bundle.root.name + "__ProbeState"
        let initPrefix = bundle.root.name + "__ProbeInit"
        let nextPrefix = bundle.root.name + "__ProbeNext"
        let expected = ["---- MODULE \(bundle.root.name) ----",
            "EXTENDS \(base.root.name)\(record == nil ? "" : ", TLC")",
            "VARIABLE \(stateName)",
            "ASSUME \(record.map { "PrintT(\($0)) /\\ " } ?? "")~\(aggregate)",
            "\(initName) == FALSE /\\ Init /\\ \(stateName) = 0",
            "\(nextName) == FALSE /\\ \(stateName)' = \(stateName)", "===="]
        let recordDeclarationPresent = record.map { name in
            base.root.tla.split(separator: "\n").filter { $0.hasPrefix("\(name) == ") }.count == 1
        } ?? true
        guard base.root.tla.split(separator: "\n").filter({ $0 == "Init ==" || $0.hasPrefix("Init == ") }).count == 1,
              base.root.tla.split(separator: "\n").filter({ $0.hasPrefix("\(aggregate) == ") }).count == 1,
              recordDeclarationPresent,
              stateName.hasPrefix(statePrefix),
              stateName.dropFirst(statePrefix.count).allSatisfy({ $0 == "_" }),
              initName.hasPrefix(initPrefix),
              initName.dropFirst(initPrefix.count).allSatisfy({ $0 == "_" }),
              nextName.hasPrefix(nextPrefix),
              nextName.dropFirst(nextPrefix.count).allSatisfy({ $0 == "_" }),
              !base.files.contains(where: {
                  $0.tla.contains(stateName) || $0.tla.contains(initName) || $0.tla.contains(nextName)
              }),
              sourceLines == expected,
              bundle.root.cfg?.split(separator: "\n").map(String.init)
                == ["INIT \(initName)", "NEXT \(nextName)", "CHECK_DEADLOCK FALSE"] + constants,
              bundle.imports.map(\.tla) == base.files.map(\.tla) else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "tla.initialEvaluationSelection",
                expected: "a zero-state check of the generated initial failure predicate",
                actual: "the emitted initial failure check differs",
                nextSafeAction: "Regenerate the TLA+ initial failure check.")
        }
    }

    package static func verify(_ action: CompiledActionExpr, rendered: String,
                       layout: CompiledLayout, binders: [BinderID: String],
                       moduleName: String? = nil, reservedNames: Set<String> = [],
                       required: Bool = false, enums: CompiledEnums = .init()) throws {
        _ = try validateAction(action, rendered: rendered, layout: layout, binders: binders,
            moduleName: moduleName, reservedNames: reservedNames, required: required, enums: enums)
    }

    /// Returns false, instead of passing silently, when the action's shape lies outside these output
    /// rules and `required` is false. A required action outside the rules, or any mismatch, throws.
    static func validateAction(_ action: CompiledActionExpr, rendered: String,
                               layout: CompiledLayout, binders: [BinderID: String],
                               moduleName: String? = nil, reservedNames: Set<String> = [],
                               required: Bool = false, enums: CompiledEnums = .init()) throws -> Bool {
        let variables = Dictionary(uniqueKeysWithValues: layout.variables.map {
            ($0.id, $0.formalName)
        })
        let occupied = reservedNames.union(layout.declarations.map(\.name))
            .union(layout.actions.map(\.renderedName))
        func checked(_ expression: CompiledExpression) -> BooleanTree? {
            booleanTree(expression, variables: variables, binders: binders,
                moduleName: moduleName, reservedNames: occupied)
        }
        func mismatch() -> CompilationDiagnostic {
            CompilationDiagnostic(
                code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "tla.action.scalarAssignments",
                expected: "the complete TLA+ action form for the compiled scalar assignment rule",
                actual: "the emitted action body differs from its compiled identities and values",
                nextSafeAction: "Report this TLA+ action emission failure."
            )
        }
        func unsupported() throws {
            if required { throw mismatch() }
        }
        var expected: [String] = []
        var usedBinderNames: Set<String> = []
        var pending: [Task] = [.action(action)]
        func schedule(_ tasks: [Task]) { pending.append(contentsOf: tasks.reversed()) }
        func controlledEquality(_ expression: CompiledExpression) -> Bool {
            guard case .equal = expression.operation, expression.children.count == 2,
                  case .stateVariable(let variable) = expression.children[0].operation,
                  variable == layout.programCounterID(),
                  case .controlLocation = expression.children[1].operation else { return false }
            return true
        }
        func directBoolean(_ expression: CompiledExpression) -> Bool {
            if controlledEquality(expression) { return true }
            switch expression.operation {
            case .not, .and, .or, .ifThenElse, .equal, .lessThan, .in:
                return checked(expression) != nil
            default: break
            }
            guard expression.children.isEmpty else { return false }
            switch expression.operation {
            case .stateVariable, .boundValue, .value(.boolean): return true
            default: return false
            }
        }
        func guarded(_ tasks: [Task], by expression: CompiledExpression) throws -> [Task] {
            guard let tree = checked(expression),
                  let defined = tree.defined else { return tasks }
            guard let guardTokens = tokens(defined) else { throw mismatch() }
            return [.token("("), .token("IF")] + guardTokens.map(Task.token)
                + [.token("THEN")] + tasks + [.token("ELSE"), .token("FALSE"), .token(")")]
        }
        while let task = pending.popLast() {
            switch task {
            case .token(let token): expected.append(token)
            case .value(let expression):
                if let value = sequenceValue(expression, variables: variables, binders: binders) {
                    guard let rendered = tokens(value) else { try unsupported(); return false }
                    expected.append(contentsOf: rendered)
                    continue
                }
                if controlledEquality(expression) {
                    schedule([.token("("), .value(expression.children[0]), .token("="),
                        .value(expression.children[1]), .token(")")])
                    continue
                }
                if let tree = checked(expression) {
                    guard let rendered = tokens(tree.value) else { throw mismatch() }
                    expected.append(contentsOf: rendered)
                    continue
                }
                if case .add = expression.operation {
                    guard let value = addition(expression, variables: variables, binders: binders, enums: enums),
                          let rendered = tokens(value.value) else { try unsupported(); return false }
                    expected.append(contentsOf: rendered)
                    continue
                }
                if expression.operation == .convert, let read = enums.integerProjectionInput(expression) {
                    pending.append(.value(read))
                    continue
                }
                guard expression.children.isEmpty else { try unsupported(); return false }
                switch expression.operation {
                case .stateVariable(let id):
                    guard let name = variables[id] else { throw mismatch() }
                    expected.append(name)
                case .boundValue(let id):
                    guard let name = binders[id] else { throw mismatch() }
                    expected.append(name)
                case .value(.integer(let value)):
                    guard let literal = tokens(checkedIntegerLiteral(value)) else { throw mismatch() }
                    expected.append(contentsOf: literal)
                case .value(.boolean(let value)): expected.append(value ? "TRUE" : "FALSE")
                case .value(let value):
                    guard let literal = tokens(try value.rendered(using: layout).description) else {
                        try unsupported(); return false
                    }
                    expected.append(contentsOf: literal)
                case .controlLocation(let id):
                    guard let name = layout.controlLocation(id)?.formalName,
                          isFormalIdentifier(name) else { try unsupported(); return false }
                    expected.append(TLAValue.string(name).description)
                default: try unsupported(); return false
                }
            case .action(let node):
                switch node {
                case .assign(let id, let value):
                    guard let name = variables[id] else { throw mismatch() }
                    let assignment: [Task] = [.token("\(name)'"), .token("="), .value(value)]
                    if case .add = value.operation,
                       let tree = addition(value, variables: variables, binders: binders, enums: enums) {
                        guard let guardTokens = tokens(tree.defined) else { throw mismatch() }
                        schedule([.token("("), .token("IF")] + guardTokens.map(Task.token)
                            + [.token("THEN")] + assignment
                            + [.token("ELSE"), .token("FALSE"), .token(")")])
                    } else { schedule(try guarded(assignment, by: value)) }
                case .unchanged(let id):
                    guard let name = variables[id] else { throw mismatch() }
                    schedule([.token("UNCHANGED"), .token(name)])
                case .guard_(let value):
                    guard directBoolean(value) else { try unsupported(); return false }
                    if case .value(.boolean) = value.operation {
                        schedule([.value(value)])
                    } else {
                        schedule(try guarded([.token("("), .value(value), .token(")"),
                            .token("="), .token("TRUE")], by: value))
                    }
                case .define(let id, let value, let body):
                    guard let name = binders[id], isFormalIdentifier(name),
                          !variables.values.contains(name),
                          usedBinderNames.insert(name).inserted else { try unsupported(); return false }
                    let definition: [Task] = [.token("("), .token("LET"), .token(name),
                        .token("=="), .value(value), .token("IN"), .action(body), .token(")")]
                    if case .add = value.operation,
                       let tree = addition(value, variables: variables, binders: binders, enums: enums) {
                        guard let guardTokens = tokens(tree.defined) else { throw mismatch() }
                        schedule([.token("("), .token("IF")] + guardTokens.map(Task.token)
                            + [.token("THEN")] + definition
                            + [.token("ELSE"), .token("FALSE"), .token(")")])
                    } else { schedule(try guarded(definition, by: value)) }
                case .and(let left, let right):
                    schedule([.token("("), .action(left), .token("/\\"), .action(right), .token(")")])
                case .or(let left, let right):
                    schedule([.token("("), .action(left), .token("\\/"), .action(right), .token(")")])
                case .ifElse(let condition, let yes, let no):
                    guard directBoolean(condition) else { try unsupported(); return false }
                    schedule(try guarded([.token("("), .token("IF"), .value(condition), .token("THEN"),
                        .token("("), .action(yes), .token(")"), .token("ELSE"),
                        .token("("), .action(no), .token(")"), .token(")")], by: condition))
                default: try unsupported(); return false
                }
            }
        }
        guard let actual = tokens(rendered), actual == expected else { throw mismatch() }
        return true
    }

    static func verifyDeclaration(_ action: CompiledAction, named name: String,
                                  body: String, module: String, layout: CompiledLayout,
                                  binders: [BinderID: String],
                                  failureDeclarations: [String], moduleName: String? = nil,
                                  reservedNames: Set<String> = [], required: Bool = false, enums: CompiledEnums = .init()) throws {
        let moduleHeader = module.components(separatedBy: "\n").first?
            .split(whereSeparator: \.isWhitespace) ?? []
        let declaredModuleName = moduleHeader.count == 4 && moduleHeader[0] == "----"
            && moduleHeader[1] == "MODULE" && moduleHeader[3] == "----"
            && isFormalIdentifier(String(moduleHeader[2])) ? String(moduleHeader[2]) : nil
        try verify(action.body, rendered: body, layout: layout, binders: binders,
            moduleName: moduleName ?? declaredModuleName, reservedNames: reservedNames, enums: enums)
        let parameters = try action.bindings.map { binding -> String in
            guard let name = binders[binding.binder], isFormalIdentifier(name) else {
                throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape,
                    stage: .validation, path: "tla.action.parameters",
                    expected: "a rendered parameter for each compiled binder",
                    actual: "a compiled binder has no valid rendered name",
                    nextSafeAction: "Report this TLA+ action emission failure.")
            }
            return name
        }
        let header = parameters.isEmpty ? name : "\(name)(\(parameters.joined(separator: ", ")))"
        try verifyRenderedActionDeclarations(module,
            declarations: [(header, "\(header) == \(body)")])
        try verifyAdditionFailures(action, module: module, layout: layout,
            binders: binders, parameters: parameters,
            failureDeclarations: failureDeclarations, required: required, enums: enums)
    }

    private static func verifyAdditionFailures(_ action: CompiledAction, module: String,
                                               layout: CompiledLayout, binders: [BinderID: String],
                                               parameters: [String],
                                               failureDeclarations: [String], required: Bool, enums: CompiledEnums) throws {
        let checkPrefix = required || (action.bindings.isEmpty && enums.integerAssignmentBinders(in: action.body, requiresProjection: false) != nil)
        // shortcut: branching continuations need their own failure rule.
        let programCounter = layout.programCounterID()
        func controlWrite(_ node: CompiledActionExpr) -> Bool {
            guard case .assign(let id, let value) = node, id == programCounter,
                  case .controlLocation = value.operation, value.children.isEmpty else { return false }
            return true
        }
        var body = action.body
        var selection: String?
        if case .and(.guard_(let condition), let guardedBody) = body,
           case .equal = condition.operation, condition.children.count == 2,
           case .stateVariable(let id) = condition.children[0].operation,
           id == programCounter,
           case .controlLocation(let location) = condition.children[1].operation,
           let variableName = layout.variables.first(where: { $0.id == id })?.formalName,
           let locationName = layout.controlLocation(location)?.formalName {
            selection = "(\(variableName) = \(TLAValue.string(locationName).description))"
            body = guardedBody
        }
        if case .and(let assignment, let tail) = body, controlWrite(tail) { body = assignment }
        func mismatch(_ name: String) -> CompilationDiagnostic {
            CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "tla.evaluationFailures.\(name)",
                expected: "the captured addition's ordered failure and operand declarations",
                actual: "a generated declaration differs or is missing",
                nextSafeAction: "Regenerate the TLA+ failure declarations from the compiled action.")
        }
        let index = action.id.ordinal
        let parameterSuffix = parameters.isEmpty ? "" : "(\(parameters.joined(separator: ", ")))"
        let lines = module.components(separatedBy: "\n")
        @discardableResult
        func verifyDeclaration(_ base: String, value: String) throws -> String {
            // The emitter may append underscores when an authored symbol owns the base name.
            let candidates = failureDeclarations.filter { declaration in
                guard let header = declaration.components(separatedBy: " == ").first,
                      header.hasSuffix(parameterSuffix) else { return false }
                let name = String(header.dropLast(parameterSuffix.count))
                return name.hasPrefix(base) && name.dropFirst(base.count).allSatisfy { $0 == "_" }
            }
            guard candidates.count == 1,
                  let header = candidates[0].components(separatedBy: " == ").first else {
                throw mismatch(base)
            }
            let expected = "\(header) == \(value)"
            guard candidates[0] == expected,
                  lines.filter({ $0.hasPrefix("\(header) == ") }) == [expected] else {
                throw mismatch(base)
            }
            return header
        }
        let variables = Dictionary(uniqueKeysWithValues: layout.variables.map {
            ($0.id, $0.formalName)
        })
        func scalarValue(_ expression: CompiledExpression) -> String? {
            if case .add = expression.operation {
                return addition(expression, variables: variables, binders: binders, enums: enums)?.value
            }
            let expression = enums.integerProjectionInput(expression) ?? expression
            guard expression.children.isEmpty else { return nil }
            switch expression.operation {
            case .stateVariable(let id): return variables[id]
            case .boundValue(let id): return binders[id]
            case .value(.integer(let value)): return checkedIntegerLiteral(value)
            default: return nil
            }
        }
        var definitions: [(name: String, value: String, addition: AdditionTree?)] = []
        var remainder = body
        while case .define(let binder, let expression, let continuation) = remainder {
            guard let name = binders[binder], let value = scalarValue(expression) else { break }
            definitions.append((name, value, addition(expression, variables: variables, binders: binders, enums: enums)))
            remainder = continuation
        }
        if definitions.contains(where: { $0.addition != nil }) {
            var pending = [remainder]
            var finalWrites = 0
            var supported = true
            while let node = pending.popLast() {
                switch node {
                case .assign(_, _) where controlWrite(node): break
                case .assign(_, let value):
                    guard case .boundValue = value.operation, value.children.isEmpty else {
                        supported = false; break
                    }
                    finalWrites += 1
                case .unchanged: break
                case .guard_(let condition):
                    guard case .value(.boolean(true)) = condition.operation,
                          condition.children.isEmpty else { supported = false; break }
                case .and(let left, let right):
                    pending.append(right)
                    pending.append(left)
                default: supported = false
                }
            }
            if supported, finalWrites > 0 {
                var occurrence = 0
                for (position, definition) in definitions.enumerated() {
                    guard let tree = definition.addition else { continue }
                    var preceding: [String] = []
                    for site in tree.sites {
                        let suffix = occurrence == 0 ? "\(index)" : "\(index)_\(occurrence)"
                        var predicate = preceding.reversed().reduce("~(\(site.guardText))") { value, guard_ in
                            "(IF \(guard_) THEN \(value) ELSE FALSE)"
                        }
                        var operands = site.operands
                        for earlier in definitions[..<position].reversed() {
                            predicate = "(LET \(earlier.name) == \(earlier.value) IN \(predicate))"
                            operands = "(LET \(earlier.name) == \(earlier.value) IN \(operands))"
                            if let guardText = earlier.addition?.defined {
                                predicate = "(IF \(guardText) THEN \(predicate) ELSE FALSE)"
                            }
                        }
                        let selected = selection.map { "((\($0)) = TRUE /\\ \(predicate))" } ?? predicate
                        let selectedFailure = try verifyDeclaration("__SwiftTLAOverflowFailure\(suffix)", value: selected)
                        try verifyDeclaration("__SwiftTLAOverflowOperands\(suffix)", value: operands)
                        try verifyDeclaration("__SwiftTLAOverflowOperation\(suffix)", value: "\"addition\"")
                        if checkPrefix {
                            let prefix = definitions[..<position].map { (name: $0.name, value: $0.value) }
                            try verifyDeclaration("__SwiftTLAOverflowBefore\(suffix)",
                                value: "(IF \(selectedFailure) THEN \(renderRHSBindingPrefix(prefix)) ELSE <<>>)")
                        }
                        preceding.append(site.guardText)
                        occurrence += 1
                    }
                }
                var aggregate: String?
                for definition in definitions.reversed() {
                    let current = definition.addition.map { "~(\($0.defined))" }
                    if let later = aggregate {
                        var continuation = "(LET \(definition.name) == \(definition.value) IN \(later))"
                        if let guardText = definition.addition?.defined {
                            continuation = "(IF \(guardText) THEN \(continuation) ELSE FALSE)"
                        }
                        aggregate = current.map { "(\($0) \\/ \(continuation))" } ?? continuation
                    } else {
                        aggregate = current
                    }
                }
                guard let aggregate else { throw mismatch("__SwiftTLAAnyEvaluationFailure\(index)") }
                try verifyDeclaration("__SwiftTLAAnyEvaluationFailure\(index)",
                    value: selection.map { "(IF \($0) THEN \(aggregate) ELSE FALSE)" } ?? aggregate)
                return
            }
        }
        if required {
            guard !definitions.contains(where: { $0.addition != nil }) else {
                throw mismatch("__SwiftTLAAnyEvaluationFailure\(index)")
            }
            let prefix = "__SwiftTLAAnyEvaluationFailure\(index)"
            let unexpected = failureDeclarations.contains { declaration in
                guard let header = declaration.components(separatedBy: " == ").first,
                      header.hasPrefix(prefix), header.hasSuffix(parameterSuffix) else { return false }
                return header.dropFirst(prefix.count).dropLast(parameterSuffix.count)
                    .allSatisfy { $0 == "_" }
            }
            guard !unexpected else { throw mismatch(prefix) }
        }
    }

    static func verifyCheckingConfiguration(_ configuration: TLCConfiguration,
                                            rendered: String, usesSymmetryReduction: Bool = false,
                                            requiringSourceDefaultDeadlock: Bool) throws {
        let lines = rendered.split(separator: "\n").map { $0.split(whereSeparator: \.isWhitespace) }
        let deadlock = lines.filter { $0.first?.hasPrefix("CHECK_DEADLOCK") == true }
        if requiringSourceDefaultDeadlock,
           !configuration.checkDeadlock || deadlock != [["CHECK_DEADLOCK", "TRUE"]] {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "tla.checking.defaultDeadlock",
                expected: "the authored #spec default CHECK_DEADLOCK TRUE",
                actual: "the emitted configuration changes the default deadlock check",
                nextSafeAction: "Report this TLA+ configuration emission failure.")
        }
        let invariants = lines.filter { $0.first?.hasPrefix("INVARIANT") == true }
        let properties = lines.filter { $0.first?.hasPrefix("PROPERT") == true }
        let expectedInvariants = configuration.assumptionsOnly ? []
            : configuration.intrinsicInvariants + configuration.invariants + configuration.reachabilityProperties
        let expectedProperties = configuration.assumptionsOnly ? []
            : configuration.properties + configuration.refinements
        let expectedDeadlock: [[Substring]] = configuration.assumptionsOnly ? []
            : [["CHECK_DEADLOCK", configuration.checkDeadlock ? "TRUE" : "FALSE"]]
        let behavior: [String]
        if configuration.assumptionsOnly {
            behavior = []
        } else {
            switch configuration.behavior {
            case .specification: behavior = ["SPECIFICATION \(configuration.specificationName)"]
            case .initialAndNext: behavior = ["INIT Init", "NEXT Next"]
            }
        }
        var expected = behavior + expectedDeadlock.map { $0.joined(separator: " ") }
            + configuration.declarations
        expected += expectedInvariants.map { "INVARIANT \($0)" }
            + expectedProperties.map { "PROPERTY \($0)" }
        if !configuration.assumptionsOnly {
            if usesSymmetryReduction && configuration.supportsSymmetryChecks {
                expected += configuration.symmetry.map { "SYMMETRY \($0)" }
            }
            if let view = configuration.view { expected.append("VIEW \(view)") }
            if let postcondition = configuration.postcondition { expected.append("POSTCONDITION \(postcondition)") }
        }
        let expectedText = expected.joined(separator: "\n") + (expected.isEmpty ? "" : "\n")
        let selectors = lines.filter { line in
            ["SPECIFICATION", "INIT", "NEXT"].contains { line.first?.hasPrefix($0) == true }
        }
        // shortcut: generated CFG directives are canonical single lines; use a CFG parser if authored directives are retained.
        guard deadlock == expectedDeadlock,
              selectors == behavior.map({ $0.split(whereSeparator: \.isWhitespace) }),
              rendered.utf8.elementsEqual(expectedText.utf8),
              invariants.allSatisfy({ $0.count == 2 && $0.first == "INVARIANT" }),
              properties.allSatisfy({ $0.count == 2 && $0.first == "PROPERTY" }),
              invariants.map({ String($0[1]) }) == expectedInvariants,
              properties.map({ String($0[1]) }) == expectedProperties else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "tla.checking.selection",
                expected: "the selected behavior, declarations, checks, reduction, view and postcondition in order",
                actual: "the emitted configuration changes a selected directive",
                nextSafeAction: "Report this TLA+ configuration emission failure.")
        }
    }

    static func verifyEvaluationSelection(_ behavior: CompiledBehavior, module: String,
                                          failureDeclarations: [String],
                                          evaluationInvariant: String?,
                                          configuration: TLCConfiguration,
                                          renderer: CompiledTLARenderer) throws {
        let lines = module.components(separatedBy: "\n")
        let variables = Dictionary(uniqueKeysWithValues: renderer.layout.variables.map {
            ($0.id, $0.formalName)
        })
        func checkedExpression(_ value: CompiledExpression) -> BooleanTree? {
            booleanTree(value, variables: variables, binders: renderer.bindings.binders,
                moduleName: renderer.moduleName,
                reservedNames: renderer.reservedNames.union(renderer.bindings.operatorNames.values)
                    .union(renderer.layout.declarations.map(\.name)).union(renderer.layout.actions.map(\.renderedName)))
        }
        func expressionFacts(_ value: CompiledExpression) throws ->
            (value: String, defined: String?, failure: String?, sites: [RenderedEvaluationFailure]) {
            if let tree = checkedExpression(value) {
                return (tree.value, tree.defined, tree.defined.map { "~(\($0))" }, tree.failures)
            }
            // Unsupported leaf semantics remain explicit premises of the action rule.
            return (try renderer.state(value), try renderer.evaluationDefined(value),
                try renderer.anyFailurePredicate(.guard_(value)), try renderer.expressionEvaluationFailures(value))
        }
        func mismatch(
            expected: String = "all emitted action failures selected by the TLC evaluation invariant",
            actual: String = "the module or configuration omits or changes that selection"
        ) -> CompilationDiagnostic {
            CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "tla.evaluationSelection",
                expected: expected, actual: actual,
                nextSafeAction: "Regenerate the evaluation invariant and TLC configuration.")
        }
        func pureGuard(_ condition: CompiledExpression) -> Bool {
            func leaf(_ expression: CompiledExpression) -> Bool {
                guard expression.children.isEmpty else { return false }
                switch expression.operation {
                case .stateVariable, .boundValue, .controlLocation, .value: return true
                default: return false
                }
            }
            guard condition.resultType == .bool else { return false }
            if leaf(condition) { return true }
            guard case .equal = condition.operation, condition.children.count == 2 else { return false }
            return condition.children.allSatisfy(leaf)
        }
        func checkableCondition(_ condition: CompiledExpression) throws -> Bool {
            if checkedExpression(condition) != nil || pureGuard(condition) { return true }
            return try renderer.evaluationDefined(condition) != nil
        }
        func composedOutcome(_ node: CompiledActionExpr, sharing scope: CandidateFailureScope) throws ->
            (failure: String?, sites: [RenderedEvaluationFailure]) {
            if case .ifElse(let condition, let yes, let no) = node,
               try checkableCondition(condition) {
                let facts = try expressionFacts(condition)
                let conditionFailure = facts.failure
                let conditionSites = facts.sites
                let defined = facts.defined
                let selected = try composedOutcome(yes, sharing: scope)
                let unselected = try composedOutcome(no, sharing: scope)
                let predicate = facts.value
                let sites = conditionSites + selected.sites.map { site in
                    let failure = "(IF \(predicate) THEN \(site.predicate) ELSE FALSE)"
                    return RenderedEvaluationFailure(
                        predicate: defined.map { "(IF \($0) THEN \(failure) ELSE FALSE)" } ?? failure,
                        operands: site.operands, kind: site.kind)
                } + unselected.sites.map { site in
                    let failure = "(IF \(predicate) THEN FALSE ELSE \(site.predicate))"
                    return RenderedEvaluationFailure(
                        predicate: defined.map { "(IF \($0) THEN \(failure) ELSE FALSE)" } ?? failure,
                        operands: site.operands, kind: site.kind)
                }
                guard selected.failure != nil || unselected.failure != nil else {
                    return (conditionFailure, sites)
                }
                let branch = "(IF \(predicate) THEN \(selected.failure ?? "FALSE") ELSE \(unselected.failure ?? "FALSE"))"
                let guarded = defined.map { "(IF \($0) THEN \(branch) ELSE FALSE)" } ?? branch
                return (conditionFailure.map { "(\($0) \\/ \(guarded))" } ?? guarded, sites)
            }
            if case .or(let left, let right) = node {
                let first = try composedOutcome(left, sharing: scope)
                let second = try composedOutcome(right, sharing: scope)
                let later = second.sites.map { site in
                    RenderedEvaluationFailure(
                        predicate: first.failure.map { "(IF \($0) THEN FALSE ELSE \(site.predicate))" }
                            ?? site.predicate,
                        operands: site.operands, kind: site.kind)
                }
                let failure: String?
                switch (first.failure, second.failure) {
                case (nil, nil): failure = nil
                case (let first?, nil), (nil, let first?): failure = first
                case (let first?, let second?): failure = "(IF \(first) THEN TRUE ELSE \(second))"
                }
                return (failure, first.sites + later)
            }
            switch node {
            case .define(_, let value, _) where checkedExpression(value) != nil:
                // shortcut: mixed action trees still recurse; extend the stack when mixed-depth owners require it.
                var definitions: [(name: String, value: String, defined: String?, failure: String?,
                    sites: [RenderedEvaluationFailure])] = []
                var remaining = node
                while case .define(let binder, let value, let body) = remaining,
                      checkedExpression(value) != nil {
                    guard let name = renderer.bindings.binders[binder] else { throw mismatch() }
                    let facts = try expressionFacts(value)
                    definitions.append((name, facts.value, facts.defined, facts.failure, facts.sites))
                    remaining = body
                }
                var continuation = try composedOutcome(remaining, sharing: scope)
                for facts in definitions.reversed() {
                    let sites = facts.sites + continuation.sites.map { site in
                        let selected = "(LET \(facts.name) == \(facts.value) IN \(site.predicate))"
                        return RenderedEvaluationFailure(
                            predicate: facts.defined.map { "(IF \($0) THEN \(selected) ELSE FALSE)" } ?? selected,
                            operands: site.operands.map { "(LET \(facts.name) == \(facts.value) IN \($0))" },
                            kind: site.kind)
                    }
                    guard let later = continuation.failure else {
                        continuation = (facts.failure, sites)
                        continue
                    }
                    let bound = "(LET \(facts.name) == \(facts.value) IN \(later))"
                    let guarded = facts.defined.map { "(IF \($0) THEN \(bound) ELSE FALSE)" } ?? bound
                    continuation = (facts.failure.map { "(\($0) \\/ \(guarded))" } ?? guarded, sites)
                }
                return continuation
            case .guard_(let condition) where checkedExpression(condition) != nil:
                let facts = try expressionFacts(condition)
                return (facts.failure, facts.sites)
            case .and(.guard_(let condition), let body):
                guard try checkableCondition(condition) else { break }
                let facts = try expressionFacts(condition)
                let conditionFailure = facts.failure
                let conditionSites = facts.sites
                let defined = facts.defined
                let second = try composedOutcome(body, sharing: scope)
                guard let bodyFailure = second.failure else { return (conditionFailure, conditionSites) }
                let predicate = facts.value
                let selected = "(IF \(predicate) THEN \(bodyFailure) ELSE FALSE)"
                let failure = defined.map { "(IF \($0) THEN \(selected) ELSE FALSE)" } ?? selected
                let sites = conditionSites + second.sites.map { site in
                    let selected = "((\(predicate)) = TRUE /\\ \(site.predicate))"
                    return RenderedEvaluationFailure(
                        predicate: defined.map { "(IF \($0) THEN \(selected) ELSE FALSE)" } ?? selected,
                        operands: site.operands, kind: site.kind)
                }
                return (conditionFailure.map { "(\($0) \\/ \(failure))" } ?? failure, sites)
            case .and(let left, let right):
                let first = try composedOutcome(left, sharing: scope)
                let second = try composedOutcome(right, sharing: scope)
                guard let rightFailure = second.failure else { return first }
                let enabled = "(ENABLED (\(try renderer.action(left))))"
                let reachedRight = "(\(enabled) /\\ \(rightFailure))"
                let failure = first.failure.map { "(\($0) \\/ \(reachedRight))" } ?? reachedRight
                let later = second.sites.map { site in
                    RenderedEvaluationFailure(predicate: "(\(enabled) /\\ \(site.predicate))",
                        operands: site.operands, kind: site.kind)
                }
                return (failure, first.sites + later)
            default: break
            }
            if case .assign(_, let value) = node {
                if let tree = checkedExpression(value) {
                    return (tree.defined.map { "~(\($0))" }, tree.failures)
                }
                let names = Dictionary(uniqueKeysWithValues: renderer.layout.variables.map {
                    ($0.id, $0.formalName)
                })
                if let tree = addition(value, variables: names, binders: renderer.bindings.binders) {
                    var preceding: [String] = []
                    let sites = tree.sites.map { site -> RenderedEvaluationFailure in
                        let predicate = preceding.reversed().reduce("~(\(site.guardText))") { result, guard_ in
                            "(IF \(guard_) THEN \(result) ELSE FALSE)"
                        }
                        preceding.append(site.guardText)
                        return .init(predicate: predicate, operands: site.operands,
                            kind: .overflow(.addition))
                    }
                    return ("~(\(tree.defined))", sites)
                }
            }
            // shortcut: non-addition child rules remain premises until their output checks are independent.
            let sites = try renderer.evaluationFailures(node, sharing: scope)
            return (try renderer.anyFailurePredicate(node, sharing: scope), sites)
        }
        func verifyComposedPayloads(_ action: CompiledAction, parameters: [String]) throws -> String? {
            let prefix = "LOCAL __SwiftTLACandidateFails\(action.id.ordinal)_"
            var declarations = failureDeclarations.filter { $0.hasPrefix(prefix) }.makeIterator()
            let scope = CandidateFailureScope(action: action) { bindings, predicate in
                guard let declaration = declarations.next() else { throw mismatch() }
                let name = declaration.dropFirst("LOCAL ".count).prefix { $0 != "(" }
                var seen: Set<String> = []
                let formals = try bindings.map(renderer.binderName).filter { seen.insert($0).inserted }
                let call = "\(name)(\(formals.joined(separator: ", ")))"
                guard declaration == "LOCAL \(call) == \(predicate)",
                      lines.filter({ $0.hasPrefix("LOCAL \(name)(") }) == [declaration] else {
                    throw mismatch(expected: "LOCAL \(call) == \(predicate)", actual: declaration)
                }
                return call
            }
            let expected = try composedOutcome(action.body, sharing: scope)
            guard declarations.next() == nil else { throw mismatch() }
            let suffix = parameters.isEmpty ? "" : "(\(parameters.joined(separator: ", ")))"
            func check(_ base: String, _ value: String) throws {
                let candidates = failureDeclarations.filter { declaration in
                    guard let header = declaration.components(separatedBy: " == ").first,
                          header.hasSuffix(suffix) else { return false }
                    let name = String(header.dropLast(suffix.count))
                    return name.hasPrefix(base) && name.dropFirst(base.count).allSatisfy { $0 == "_" }
                }
                guard candidates.count == 1,
                      let header = candidates[0].components(separatedBy: " == ").first,
                      candidates[0] == "\(header) == \(value)",
                      lines.filter({ $0.hasPrefix("\(header) == ") }) == candidates else {
                    throw mismatch(expected: "\(base)\(suffix) == \(value)",
                        actual: candidates.joined(separator: "\n"))
                }
            }
            var occurrences: [String: Int] = [:]
            for site in expected.sites {
                let failurePrefix: String
                let operandsPrefix: String?
                let operation: String?
                switch site.kind {
                case .noMatchingCase:
                    (failurePrefix, operandsPrefix, operation) = ("__SwiftTLANoMatchingCaseFailure", nil, nil)
                case .overflow(let kind):
                    (failurePrefix, operandsPrefix, operation) =
                        ("__SwiftTLAOverflowFailure", "__SwiftTLAOverflowOperands", kind.rawValue)
                case .divisionByZero:
                    (failurePrefix, operandsPrefix, operation) =
                        ("__SwiftTLADivisionByZeroFailure", "__SwiftTLADivisionByZeroDivisor", nil)
                case .negativeModuloDivisor:
                    (failurePrefix, operandsPrefix, operation) =
                        ("__SwiftTLANegativeModuloDivisorFailure", "__SwiftTLANegativeModuloDivisorValue", nil)
                case .functionArgumentOutsideDomain:
                    (failurePrefix, operandsPrefix, operation) =
                        ("__SwiftTLAFunctionArgumentOutsideDomainFailure", nil, nil)
                case .sequenceIndexOutOfBounds:
                    (failurePrefix, operandsPrefix, operation) =
                        ("__SwiftTLASequenceIndexOutOfBoundsFailure", "__SwiftTLASequenceIndexOutOfBoundsOperands", nil)
                case .emptySequence:
                    (failurePrefix, operandsPrefix, operation) = ("__SwiftTLAEmptySequenceFailure", nil, nil)
                }
                let occurrence = occurrences[failurePrefix, default: 0]
                occurrences[failurePrefix] = occurrence + 1
                let siteSuffix = occurrence == 0 ? "\(action.id.ordinal)" : "\(action.id.ordinal)_\(occurrence)"
                try check("\(failurePrefix)\(siteSuffix)", site.predicate)
                if let operandsPrefix, let operands = site.operands {
                    try check("\(operandsPrefix)\(siteSuffix)", operands)
                } else if operandsPrefix != nil { throw mismatch() }
                if let operation {
                    try check("__SwiftTLAOverflowOperation\(siteSuffix)", "\"\(operation)\"")
                }
            }
            return expected.failure
        }
        var references: [String] = []
        for index in behavior.enabledActionIndices {
            let prefix = "__SwiftTLAAnyEvaluationFailure\(index)"
            let action = behavior.actions[index]
            let parameters = try action.bindings.map { try renderer.binderName($0.binder) }
            let checksComposition: Bool
            switch action.body {
            case .define, .or, .and, .ifElse, .existsAction: checksComposition = true
            case .guard_(let condition): checksComposition = checkedExpression(condition) != nil
            case .assign(_, let value): checksComposition = checkedExpression(value) != nil
            default: checksComposition = false
            }
            let checkedComposition = checksComposition
                ? try verifyComposedPayloads(action, parameters: parameters) : nil
            let parameterSuffix = parameters.isEmpty ? "" : "(\(parameters.joined(separator: ", ")))"
            let candidates = failureDeclarations.filter { declaration in
                guard let header = declaration.components(separatedBy: " == ").first else { return false }
                guard header.hasPrefix(prefix), header.hasSuffix(parameterSuffix) else { return false }
                let suffix = header.dropFirst(prefix.count).dropLast(parameterSuffix.count)
                return suffix.allSatisfy { $0 == "_" }
            }
            guard candidates.count <= 1,
                  !checksComposition || (checkedComposition != nil) == !candidates.isEmpty else {
                throw mismatch()
            }
            guard let declaration = candidates.first else { continue }
            guard lines.filter({ $0 == declaration }).count == 1,
                  let header = declaration.components(separatedBy: " == ").first else { throw mismatch() }
            if let checkedComposition, declaration != "\(header) == \(checkedComposition)" {
                throw mismatch(expected: "\(header) == \(checkedComposition)", actual: declaration)
            }
            let name = String(header.dropLast(parameterSuffix.count))
            guard !parameters.isEmpty else {
                references.append(name)
                continue
            }
            let domains = try zip(parameters, action.bindings).map { parameter, binding in
                let domain = try binding.literalMembers.map {
                    try CompiledValue.set(Set($0)).rendered(using: renderer.layout).description
                } ?? renderer.state(binding.domain)
                return "\(parameter) \\in \(domain)"
            }
            let call = "\(name)(\(parameters.joined(separator: ", ")))"
            if action.bindings.allSatisfy({ $0.literalMembers != nil }) {
                references.append("(\\E \(domains.joined(separator: ", ")): \(call))")
            } else {
                references.append(domains.reversed().reduce(call) { "(\\E \($1): \($0))" })
            }
        }
        guard let evaluationInvariant else {
            guard references.isEmpty else { throw mismatch() }
            return
        }
        guard evaluationInvariant.hasPrefix("__SwiftTLAEvaluationOK"),
              evaluationInvariant.dropFirst("__SwiftTLAEvaluationOK".count).allSatisfy({ $0 == "_" }),
              !references.isEmpty else { throw mismatch() }
        let expected = "\(evaluationInvariant) == "
            + references.map { "~(\($0))" }.joined(separator: " /\\ ")
        let configurationText = try configuration.render(usesSymmetryReduction: false)
        guard lines.filter({ $0.hasPrefix("\(evaluationInvariant) == ") }) == [expected],
              failureDeclarations.filter({ $0.hasPrefix("\(evaluationInvariant) == ") }) == [expected],
              configuration.intrinsicInvariants.filter({ $0 == evaluationInvariant }).count == 1,
              configuration.assumptionsOnly
                || configurationText.components(separatedBy: "\n").contains("INVARIANT \(evaluationInvariant)")
        else { throw mismatch() }
    }

    static func verifyFiniteInvocations(_ behavior: CompiledBehavior,
                                        layout: CompiledLayout, binders: [BinderID: String],
                                        module: String, renderState: ((CompiledExpression) throws -> String)? = nil) throws {
        func mismatch() -> CompilationDiagnostic {
            CompilationDiagnostic(code: .unsupportedGeneratedValueShape,
                stage: .validation, path: "tla.Next.finiteInvocations",
                expected: "every compiled finite action call exactly once in the emitted Next relation",
                actual: "a call alias or the complete Next disjunction differs",
                nextSafeAction: "Report this TLA+ action-call emission failure.")
        }
        guard behavior.actions.count == layout.actions.count else { throw mismatch() }
        let included = layout.actions.indices.filter { !layout.actions[$0].declaration.name.isEmpty }
        guard !layout.variables.isEmpty || !included.isEmpty else { return }
        let lines = module.components(separatedBy: "\n")
        let names = layout.variables.map(\.formalName)
        let frame = names.count == 1 ? names[0] : "<<\(names.joined(separator: ", "))>>"
        func unboundActionName(_ id: ActionID) -> String? {
            guard behavior.actions.indices.contains(id.ordinal), layout.actions.indices.contains(id.ordinal),
                  behavior.actions[id.ordinal].bindings.isEmpty else { return nil }
            return layout.actions[id.ordinal].renderedName
        }
        func selector(_ expression: CompiledExpression) throws -> String {
            var node = expression
            var fields: [String] = []
            while case .recordAccess(let field) = node.operation, node.children.count == 1 {
                fields.append(isTLARecordFieldName(field) ? ").\(field)" : ")[\(TLAValue.string(field))]")
                node = node.children[0]
            }
            if case .stateVariable(let id) = node.operation, node.children.isEmpty,
               layout.variables.indices.contains(id.ordinal), layout.variables[id.ordinal].id == id {
                return String(repeating: "(", count: fields.count) + layout.variables[id.ordinal].formalName
                    + fields.reversed().joined()
            }
            guard let renderState else { throw mismatch() }
            return try renderState(expression)
        }
        let specifications = [(layout.specificationName, behavior.fairness)]
            + behavior.fairnessProfiles.map { ($0.operatorName, $0.fairness) }
        // Bound fairness scopes still need their own invocation check.
        for (name, fairness) in specifications {
            let prefix = ["\(name) ==", "  /\\ Init", "  /\\ [][Next]_\(frame)"]
            let clauses = try fairness.map { condition -> String? in
                let subscriptFrame = try condition.projection.map { "(\(try selector($0)))" } ?? frame
                if let value = condition.preserved {
                    guard case .next = condition.scope else { throw mismatch() }
                    return "  /\\ \(condition.isStrong ? "SF" : "WF")_\(subscriptFrame)(Next /\\ UNCHANGED (\(try selector(value))))"
                }
                let action: String
                switch condition.scope {
                case .next: action = "Next"
                case .action(let id):
                    guard let name = unboundActionName(id) else { return nil }
                    action = name
                case .actionGroup(let ids):
                    let names = ids.compactMap(unboundActionName)
                    guard !names.isEmpty, names.count == ids.count else { return nil }
                    action = "(" + names.joined(separator: " \\/ ") + ")"
                default: return nil
                }
                return "  /\\ \(condition.isStrong ? "SF" : "WF")_\(subscriptFrame)(\(action))"
            }
            guard let definition = definitionBlock(name, in: lines), definition.starts(with: prefix),
                  let emittedClauses = fairnessConjuncts(definition.dropFirst(prefix.count)),
                  emittedClauses.count == fairness.count,
                  zip(clauses, emittedClauses).allSatisfy({ expected, emitted in
                      expected.map { $0 == emitted } ?? true
                  }) else {
                throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                    path: "tla.\(name)", expected: "the compiled Init, stuttering Next, complete state frame and checked fairness clauses",
                    actual: "the emitted \(name) changes its behavior or a checked fairness clause",
                    nextSafeAction: "Report this TLA+ behavior emission failure.")
            }
        }
        let enabled = Set(behavior.enabledActionIndices)
        func values(_ binding: CompiledActionBinding) -> [CompiledValue]? {
            guard case .set(let element) = binding.domain.resultType,
                  element == .int || element == .bool else { return nil }
            let members: [CompiledValue]
            if let literal = binding.literalMembers {
                members = literal
            } else if case .value(.set(let set)) = binding.domain.operation {
                members = set.sorted()
            } else { return nil }
            guard members.allSatisfy({ value in
                switch (value, element) {
                case (.integer, .int), (.boolean, .bool): true
                default: false
                }
            }) else { return nil }
            return members
        }
        func scalar(_ value: CompiledValue) -> String {
            switch value {
            case .integer(let integer): checkedIntegerLiteral(integer)
            case .boolean(let boolean): boolean ? "TRUE" : "FALSE"
            default: preconditionFailure("finite invocation preflight rejected non-scalar values")
            }
        }
        // shortcut: state-dependent and non-scalar domains need their own invocation rule; extend this check when those rules exist.
        guard included.allSatisfy({ index in
            enabled.contains(index) && behavior.actions[index].bindings.allSatisfy { values($0) != nil }
        }) else { return }

        var invocations: [String] = []
        var aliases: [(header: String, definition: String)] = []
        for index in included {
            let name = layout.actions[index].renderedName
            let bindings = behavior.actions[index].bindings
            if bindings.contains(where: { $0.literalMembers == nil }) {
                let names = try bindings.map { binding in
                    guard let name = binders[binding.binder] else { throw mismatch() }
                    return name
                }
                let domains = zip(names, bindings).map { binder, binding in
                    let members = Set(values(binding)!).map(scalar).sorted().joined(separator: ", ")
                    return "\(binder) \\in {\(members)}"
                }
                let call = "\(name)(\(names.joined(separator: ", ")))"
                invocations.append(domains.reversed().reduce(call) { "(\\E \($1): \($0))" })
                continue
            }
            var tuples: [(arguments: [String], indices: [Int])] = [([], [])]
            for binding in bindings {
                let values = values(binding)!.map(scalar)
                tuples = tuples.flatMap { tuple in
                    values.enumerated().map { offset, value in
                        (tuple.arguments + [value], tuple.indices + [offset])
                    }
                }
            }
            for tuple in tuples {
                if tuple.indices.isEmpty {
                    invocations.append(name)
                } else {
                    let alias = name + "__" + tuple.indices.map(String.init).joined(separator: "_")
                    invocations.append(alias)
                    aliases.append((alias, "\(alias) == \(name)(\(tuple.arguments.joined(separator: ", ")))"))
                }
            }
        }
        try verifyRenderedActionDeclarations(module, declarations: aliases)
        guard hasInvocationDisjunction(invocations, in: lines) else { throw mismatch() }
    }

    package struct FiniteActionCatalog: Sendable {
        package let invocations: [RenderedAction]
        package let physicalInvocations: [String]
        package let frameFields: [String]
        package let fairnessConjuncts: [String]
    }

    package static func unboundActionCatalog(in rendered: RenderedSpecification, layout: CompiledLayout) -> FiniteActionCatalog? {
        let actions = layout.actions.filter { !$0.declaration.name.isEmpty }
        let invocations = rendered.actions
        let names = invocations.map(\.renderedName)
        let fields = layout.variables.map(\.formalName)
        guard actions.count == invocations.count, !actions.isEmpty, fields.count > 1,
              actions.map(\.renderedName) == names,
              zip(actions, invocations).allSatisfy({ $0.0.declaration.name.utf8.elementsEqual($0.1.sourceName.utf8) }),
              invocations.allSatisfy({ $0.arguments.isEmpty }) else { return nil }
        return finiteActionCatalog(in: rendered, frameFields: fields, matching: invocations)
    }

    package static func finiteActionCatalog(
        in rendered: RenderedSpecification, frameFields fields: [String], matching expected: [RenderedAction]
    ) -> FiniteActionCatalog? {
        let invocations = rendered.actions
        let names = invocations.map(\.renderedName)
        guard !expected.isEmpty, fields.count > 1, expected.count == invocations.count,
              Set(names).count == names.count,
              zip(expected, invocations).allSatisfy({ left, right in
                  left.sourceName.utf8.elementsEqual(right.sourceName.utf8)
                      && left.renderedName.utf8.elementsEqual(right.renderedName.utf8)
                      && left.emittedInvocationName.utf8.elementsEqual(right.emittedInvocationName.utf8)
              }) else { return nil }

        let module = rendered.tlaBundle.root.tla
        let aliases = expected.filter { !$0.arguments.isEmpty }.map {
            (header: $0.renderedName, definition: "\($0.renderedName) == \($0.emittedInvocationName)")
        }
        do { try verifyRenderedActionDeclarations(module, declarations: aliases) }
        catch { return nil }
        let lines = module.components(separatedBy: "\n")
        guard let physicalInvocations = physicalNextInvocations(in: lines, directNext: names == ["Next"]),
              physicalInvocations.elementsEqual(names, by: { $0.utf8.elementsEqual($1.utf8) }),
              let fairness = emittedSpecFairness(in: lines, frameFields: fields) else { return nil }
        return .init(invocations: invocations, physicalInvocations: physicalInvocations,
                     frameFields: fields, fairnessConjuncts: fairness)
    }

    package static func emittedSpecFairness(in lines: [String], frameFields fields: [String]) -> [String]? {
        let frame = "<<\(fields.joined(separator: ", "))>>"
        let prefix = ["Spec ==", "  /\\ Init", "  /\\ [][Next]_\(frame)"]
        let and = "  /\\ "
        guard definitionBlock("vars", in: lines) == ["vars == \(frame)"],
              let body = definitionBlock("Spec", in: lines), body.starts(with: prefix) else { return nil }
        return fairnessConjuncts(body.dropFirst(prefix.count))?.map { String($0.dropFirst(and.count)) }
    }

    private static func fairnessConjuncts(_ lines: ArraySlice<String>) -> [String]? {
        let conjunction = "  /\\ "
        var clauses: [String] = []
        var depth = 0
        for line in lines {
            if depth == 0 {
                guard line.hasPrefix(conjunction), line.count > conjunction.count else { return nil }
                clauses.append(line)
            } else {
                clauses[clauses.count - 1] += "\n" + line
            }
            // The renderer puts a local operator's IN on a new line inside parentheses.
            var quoted = false
            var escaped = false
            for character in line {
                if escaped { escaped = false }
                else if quoted && character == "\\" { escaped = true }
                else if character == "\"" { quoted.toggle() }
                else if !quoted && character == "(" { depth += 1 }
                else if !quoted && character == ")" {
                    guard depth > 0 else { return nil }
                    depth -= 1
                }
            }
            guard !quoted else { return nil }
        }
        return depth == 0 ? clauses : nil
    }

    private static func hasInvocationDisjunction(_ invocations: [String], in lines: [String]) -> Bool {
        physicalNextInvocations(in: lines, directNext: invocations == ["Next"]) == invocations
    }

    private static func physicalNextInvocations(in lines: [String], directNext: Bool) -> [String]? {
        guard let definition = definitionBlock("Next", in: lines), let header = definition.first else { return nil }
        if directNext { return ["Next"] }
        if definition == ["Next == FALSE"] { return [] }
        if definition.count == 1 {
            let prefix = "Next == "
            guard header.hasPrefix(prefix) else { return nil }
            return [String(header.dropFirst(prefix.count))]
        }
        let prefix = "  \\/ "
        let operands = definition.dropFirst()
        guard header == "Next ==", operands.count > 1, operands.allSatisfy({ $0.hasPrefix(prefix) }) else { return nil }
        return operands.map { String($0.dropFirst(prefix.count)) }
    }

    private static func definitionBlock(_ name: String, in lines: [String]) -> [String]? {
        let starts = lines.indices.filter { lines[$0] == "\(name) ==" || lines[$0].hasPrefix("\(name) == ") }
        guard starts.count == 1, let start = starts.first, start + 1 < lines.count,
              let end = lines[(start + 1)...].firstIndex(of: "") else { return nil }
        return Array(lines[start..<end])
    }

    package static func tokens(_ source: String) -> [String]? {
        let text = source as NSString
        return tokenSpans(source)?.map { text.substring(with: $0) }
    }

    package static func tokenSpans(_ source: String) -> [NSRange]? {
        guard let tokenPattern else { return nil }
        let text = source as NSString
        var offset = 0
        var result: [NSRange] = []
        while offset < text.length {
            guard let match = tokenPattern.firstMatch(in: source,
                    range: NSRange(location: offset, length: text.length - offset)),
                  match.range.location == offset else { return nil }
            let token = text.substring(with: match.range)
            if token.first?.isWhitespace == false { result.append(match.range) }
            offset = match.range.upperBound
        }
        return result
    }
}
