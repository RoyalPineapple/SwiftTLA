import SwiftTLA
private func typeKeyNode(_ tag: String, _ fields: [String] = []) -> String {
    tag + "[" + fields.map { "\($0.utf8.count):\($0)" }.joined() + "]"
}

func nativeTypeKey(_ type: CompiledValueType) -> String {
    func fields(_ values: [CompiledFieldType]) -> [String] {
        values.map { typeKeyNode("field", [$0.name, nativeTypeKey($0.type)]) }
    }
    switch type {
    case .unknown: return typeKeyNode("unknown")
    case .int: return typeKeyNode("int")
    case .bool: return typeKeyNode("bool")
    case .string: return typeKeyNode("string")
    case .modelValue: return typeKeyNode("modelValue")
    case .controlLocation: return typeKeyNode("controlLocation")
    case .named(let name): return typeKeyNode("named", [name])
    case .parameter(let name): return typeKeyNode("parameter", [name])
    case .finite(let values): return typeKeyNode("finite", values.map(typeValueKey))
    case .union(let types): return typeKeyNode("union", types.map(nativeTypeKey))
    case .oneOf(let first, let second): return typeKeyNode("oneOf", [nativeTypeKey(first), nativeTypeKey(second)])
    case .set(let element): return typeKeyNode("set", [nativeTypeKey(element)])
    case .array(let element): return typeKeyNode("array", [nativeTypeKey(element)])
    case .dictionary(let key, let value): return typeKeyNode("dictionary", [nativeTypeKey(key), nativeTypeKey(value)])
    case .record(let members): return typeKeyNode("record", fields(members))
    case .nominalRecord(let name, let members): return typeKeyNode("nominalRecord", [name] + fields(members))
    case .tuple(let elements):
        return typeKeyNode("tuple", elements.map(nativeTypeKey))
    }
}

private func typeValueKey(_ value: CompiledValue) -> String {
    switch value {
    case .integer(let value): return typeKeyNode("int", [String(value)])
    case .boolean(let value): return typeKeyNode("bool", [String(value)])
    case .string(let value): return typeKeyNode("string", [value])
    case .constant(let value): return typeKeyNode("constant", [value])
    case .controlLocation(let id): return typeKeyNode("location", [String(id.ordinal)])
    case .set(let values): return typeKeyNode("set", values.sorted().map(typeValueKey))
    case .tuple(let values): return typeKeyNode("tuple", values.map(typeValueKey))
    case .record(let record):
        return typeKeyNode("record", record.fields.map { typeKeyNode("field", [typeValueKey($0.key), typeValueKey($0.value)]) })
    case .function(let values):
        return typeKeyNode("function", values.keys.sorted().map { typeKeyNode("entry", [typeValueKey($0), typeValueKey(values[$0]!)]) })
    }
}

private func typeValueKey(_ value: TLAValue) -> String {
    switch value {
    case .int(let value): return typeKeyNode("int", [String(value)])
    case .bool(let value): return typeKeyNode("bool", [String(value)])
    case .string(let value): return typeKeyNode("string", [value])
    case .constant(let value): return typeKeyNode("constant", [value])
    case .set(let values): return typeKeyNode("set", values.sorted().map(typeValueKey))
    case .tuple(let values): return typeKeyNode("tuple", values.map(typeValueKey))
    case .record(let record):
        return typeKeyNode("record", record.fields.map { typeKeyNode("field", [$0.name, typeValueKey($0.value)]) })
    case .function(let values):
        return typeKeyNode("function", values.keys.sorted().map { typeKeyNode("entry", [typeValueKey($0), typeValueKey(values[$0]!)]) })
    }
}

func alphaKey(_ action: ActionExpr) -> String {
    alphaKey(action, bindingNames: [])
}

func alphaKey(_ action: ActionExpr, bindingNames: [String], preservingEvaluation: Bool = false) -> String {
    var next = 0
    var environment: [String: String] = [:]
    for name in bindingNames {
        let (_, extended) = fresh(name, environment: environment, next: &next)
        environment = extended
    }
    let preservesWriteArms = hasScheduledWriteAndFork(action)
    if preservingEvaluation || preservesWriteArms {
        return actionKey(action, environment: environment, next: &next, preservingForks: preservesWriteArms)
    }
    let branches = ActionNormalization.branches(of: action) { semanticStateBranches($0).map(ActionExpr.guard_) }
    let keys = branches.map {
        actionKey($0, environment: environment, next: &next, preservingForks: false)
    }
    return "or[\(keys.joined(separator: ","))]"
}

/// A fork in a scheduled action determines the arm reported by each reached write.
private func hasScheduledWriteAndFork(_ action: ActionExpr) -> Bool {
    var pending = [action]
    var sawWrite = false
    var sawFork = false
    while let expression = pending.popLast() {
        switch expression {
        case .define(let definition, _, let body):
            sawWrite = sawWrite || definition.writeTarget != nil
            pending.append(body)
        case .existsAction(_, _, let body):
            pending.append(body)
        case .or(let left, let right), .ifElse(_, let left, let right):
            sawFork = true
            pending.append(right)
            pending.append(left)
        case .and(let left, let right):
            pending.append(right)
            pending.append(left)
        case .authoredTurn, .assign, .unchanged, .guard_, .authoredGuard, .queueCapacityGuard:
            break
        }
        if sawWrite && sawFork { return true }
    }
    return false
}

/// Splits only disjunctions that occur inside a Boolean guard. Swift can group
/// `a && (b || c)` into one `StateExpr` before that condition meets an action
/// update, while the syntax parser retains separate action guards. Both spell
/// the same transition relation.
private enum SemanticStateBranchTask {
    case expression(StateExpr)
    case concatenate
    case conjoin
}

private func semanticStateBranches(_ expression: StateExpr) -> [StateExpr] {
    var tasks = [SemanticStateBranchTask.expression(expression)]
    var branches: [[StateExpr]] = []
    while let task = tasks.popLast() {
        switch task {
        case .expression(let expression):
            switch expression {
            case .or(let left, let right):
                tasks.append(.concatenate)
                tasks.append(.expression(right))
                tasks.append(.expression(left))
            case .and(let left, let right):
                tasks.append(.conjoin)
                tasks.append(.expression(right))
                tasks.append(.expression(left))
            default:
                branches.append([expression])
            }
        case .concatenate:
            let right = branches.removeLast()
            let left = branches.removeLast()
            branches.append(left + right)
        case .conjoin:
            let right = branches.removeLast()
            let left = branches.removeLast()
            branches.append(left.flatMap { leftBranch in
                right.map { rightBranch in .and(leftBranch, rightBranch) }
            })
        }
    }
    return branches[0]
}

func alphaKey(_ expression: StateExpr) -> String {
    var next = 0
    return stateKey(expression, environment: [:], next: &next)
}

func alphaKey(_ expression: TemporalCondition<StateExpr>) -> String {
    switch expression {
    case .always(let state): return "always(\(alphaKey(state)))"
    case .eventually(let state): return "eventually(\(alphaKey(state)))"
    case .alwaysEventually(let state): return "alwaysEventually(\(alphaKey(state)))"
    case .eventuallyAlways(let state): return "eventuallyAlways(\(alphaKey(state)))"
    case .leadsTo(let from, let to): return "leadsTo(\(alphaKey(from)),\(alphaKey(to)))"
    case .all(let conditions): return "all[" + conditions.map { alphaKey($0) }.joined(separator: ",") + "]"
    case .conditional(let predicate, let yes, let no):
        return "conditional(\(alphaKey(predicate)),\(alphaKey(yes)),\(alphaKey(no)))"
    }
}

func fresh(_ name: String, environment: [String: String], next: inout Int) -> (String, [String: String]) {
    let canonical = "@\(next)"
    next += 1
    var extended = environment
    extended[name] = canonical
    return (canonical, extended)
}

private enum ActionKeyTask {
    case expression(ActionExpr, environment: [String: String])
    case finish(Int, ([String]) -> String)
}

private enum ActionAssociativeOperation: String {
    case and
    case or
}

private func actionKey(
    _ action: ActionExpr, environment: [String: String], next: inout Int, preservingForks: Bool
) -> String {
    var tasks = [ActionKeyTask.expression(action, environment: environment)]
    var parts: [String] = []
    while let task = tasks.popLast() {
        switch task {
        case .finish(let count, let formatter):
            let start = parts.count - count
            let values = Array(parts[start...])
            parts.removeSubrange(start...)
            parts.append(formatter(values))
        case .expression(let expression, let environment):
            func state(_ value: StateExpr) -> String {
                stateKey(value, environment: environment, next: &next)
            }
            switch expression {
            case .authoredTurn(let turn):
                parts.append(typeKeyNode("authoredTurn", [String(turn.index), turn.method, turn.identity]))
            case .assign(let variable, let value):
                parts.append("assign(\(variable),\(state(value)))")
            case .unchanged(let variable):
                parts.append("unchanged(\(variable))")
            case .guard_(let condition), .authoredGuard(let condition, _), .queueCapacityGuard(let condition):
                parts.append("guard(\(state(condition)))")
            case .existsAction(let variable, let set, let body):
                let setKey = state(set)
                let (canonical, extended) = fresh(variable, environment: environment, next: &next)
                tasks.append(.finish(1) { "existsAction(\(canonical),\(setKey),\($0[0]))" })
                tasks.append(.expression(body, environment: extended))
            case .define(let definition, let value, let body):
                let valueKey = state(value)
                let (canonical, extended) = fresh(definition.name, environment: environment, next: &next)
                let target = definition.writeTarget.map { "," + typeKeyNode("scheduledWrite.v1", [$0]) } ?? ""
                tasks.append(.finish(1) { "define(\(canonical),\(valueKey),\($0[0])\(target))" })
                tasks.append(.expression(body, environment: extended))
            case .ifElse(let condition, let then, let otherwise):
                let conditionKey = state(condition)
                tasks.append(.finish(2) { "if(\(conditionKey),\($0[0]),\($0[1]))" })
                tasks.append(.expression(otherwise, environment: environment))
                tasks.append(.expression(then, environment: environment))
            case .and:
                scheduleKeyOperands(.and, expression, environment: environment, tasks: &tasks)
            case .or(let left, let right) where preservingForks:
                tasks.append(.finish(2) { typeKeyNode("actionFork", $0) })
                tasks.append(.expression(right, environment: environment))
                tasks.append(.expression(left, environment: environment))
            case .or:
                scheduleKeyOperands(.or, expression, environment: environment, tasks: &tasks)
            }
        }
    }
    return parts[0]
}

private func scheduleKeyOperands(
    _ operation: ActionAssociativeOperation,
    _ action: ActionExpr,
    environment: [String: String],
    tasks: inout [ActionKeyTask]
) {
    var pending = [action]
    var operands: [ActionExpr] = []
    while let expression = pending.popLast() {
        switch (operation, expression) {
        case (.and, .and(let left, let right)), (.or, .or(let left, let right)):
            pending.append(right)
            pending.append(left)
        case (.and, .guard_(let condition)), (.and, .authoredGuard(let condition, _)), (.and, .queueCapacityGuard(let condition)):
            var conditions = [condition]
            while let candidate = conditions.popLast() {
                if case .and(let left, let right) = candidate {
                    conditions.append(right)
                    conditions.append(left)
                } else {
                    operands.append(.guard_(candidate))
                }
            }
        default:
            operands.append(expression)
        }
    }
    tasks.append(.finish(operands.count) {
        "\(operation.rawValue)[\($0.joined(separator: ","))]"
    })
    for operand in operands.reversed() {
        tasks.append(.expression(operand, environment: environment))
    }
}

private enum StateKeyTask {
    case expression(StateExpr, environment: [String: String])
    case finish(Int, ([String]) -> String)
    case bind(StateKeyBinding, variable: String, body: StateExpr, environment: [String: String])
    case formalOperator(FormalOperator, environment: [String: String], style: FormalOperatorKeyStyle)
    case formalArgument(FormalCallArgument, environment: [String: String])
    case letOperators([LocalOperator], index: Int, body: StateExpr, environment: [String: String], declarations: [String])
    case letOperatorAfterDomain([LocalOperator], index: Int, body: StateExpr, environment: [String: String], declarations: [String])
    case letOperatorAfterBody([LocalOperator], index: Int, body: StateExpr, environment: [String: String], declarations: [String], domain: String, parameters: [String])
}

private enum StateKeyBinding {
    case filter
    case map
    case sequenceSelect
    case function
    case forall
    case exists
    case choose(_SelectionResultTypeHint?)
    case letValue(eager: Bool)
}

private enum FormalOperatorKeyStyle {
    case operation
    case argument
}

func stateKey(_ expression: StateExpr, environment: [String: String], next: inout Int) -> String {
    var tasks = [StateKeyTask.expression(expression, environment: environment)]
    var parts: [String] = []

    func schedule(
        _ expressions: [StateExpr],
        environment: [String: String],
        formatter: @escaping ([String]) -> String
    ) {
        tasks.append(.finish(expressions.count, formatter))
        for expression in expressions.reversed() {
            tasks.append(.expression(expression, environment: environment))
        }
    }

    func schedule(_ name: String, _ expressions: [StateExpr], environment: [String: String]) {
        schedule(expressions, environment: environment) { "\(name)(\($0.joined(separator: ",")))" }
    }

    func allocate(_ parameters: [String], environment: [String: String]) -> ([String], [String: String]) {
        var extended = environment
        var canonical: [String] = []
        for parameter in parameters {
            let (name, nextEnvironment) = fresh(parameter, environment: extended, next: &next)
            canonical.append(name)
            extended = nextEnvironment
        }
        return (canonical, extended)
    }

    while let task = tasks.popLast() {
        switch task {
        case .finish(let count, let formatter):
            let start = parts.count - count
            let values = Array(parts[start...])
            parts.removeSubrange(start...)
            parts.append(formatter(values))
        case .bind(let binding, let variable, let body, let environment):
            let (canonical, extended) = fresh(variable, environment: environment, next: &next)
            tasks.append(.finish(2) { values in
                switch binding {
                case .filter: return "filter(\(values[0]),\(canonical),\(values[1]))"
                case .map: return "map(\(values[1]),\(canonical),\(values[0]))"
                case .sequenceSelect: return "sequenceSelect(\(values[0]),\(canonical),\(values[1]))"
                case .function: return "function(\(values[0]),\(canonical),\(values[1]))"
                case .forall: return "forall(\(values[0]),\(canonical),\(values[1]))"
                case .exists: return "exists(\(values[0]),\(canonical),\(values[1]))"
                case .choose(let preferredType):
                    let kind = switch preferredType?.shape {
                    case .integer: "selectInt"
                    case .boolean: "selectBool"
                    default: "choose"
                    }
                    return "\(kind)(\(values[0]),\(canonical),\(values[1]))"
                case .letValue(let eager):
                    let name = eager ? "swiftLetValue" : "letValue"
                    return "\(name)(\(canonical),\(values[0]),\(values[1]))"
                }
            })
            tasks.append(.expression(body, environment: extended))
        case .formalOperator(let operation, let environment, let style):
            switch operation {
            case .reference(let name, let arity):
                parts.append("operator(\(environment[name] ?? name),\(arity))")
            case .lambda(let lambda):
                let (parameters, extended) = allocate(lambda.parameters, environment: environment)
                tasks.append(.finish(1) { values in
                    let name = switch style {
                    case .operation: "lambda"
                    case .argument: "operatorLambda"
                    }
                    return "\(name)([\(parameters.joined(separator: ","))],\(values[0]))"
                })
                tasks.append(.expression(lambda.body, environment: extended))
            }
        case .formalArgument(let argument, let environment):
            switch argument {
            case .value(let expression):
                tasks.append(.finish(1) { "value(\($0[0]))" })
                tasks.append(.expression(expression, environment: environment))
            case .operator(let operation):
                tasks.append(.formalOperator(operation, environment: environment, style: .argument))
            }
        case .letOperators(let operators, let index, let body, let environment, let declarations):
            guard index < operators.count else {
                tasks.append(.finish(1) { "letIn([\(declarations.joined(separator: ","))],\($0[0]))" })
                tasks.append(.expression(body, environment: environment))
                continue
            }
            if let domain = operators[index].domain {
                tasks.append(.letOperatorAfterDomain(operators, index: index, body: body, environment: environment, declarations: declarations))
                tasks.append(.expression(domain, environment: environment))
            } else {
                let (parameters, extended) = allocate(operators[index].parameters, environment: environment)
                tasks.append(.letOperatorAfterBody(operators, index: index, body: body, environment: environment, declarations: declarations, domain: "unbounded", parameters: parameters))
                tasks.append(.expression(operators[index].body, environment: extended))
            }
        case .letOperatorAfterDomain(let operators, let index, let body, let environment, let declarations):
            let domain = parts.removeLast()
            let (parameters, extended) = allocate(operators[index].parameters, environment: environment)
            tasks.append(.letOperatorAfterBody(operators, index: index, body: body, environment: environment, declarations: declarations, domain: domain, parameters: parameters))
            tasks.append(.expression(operators[index].body, environment: extended))
        case .letOperatorAfterBody(let operators, let index, let body, let environment, let declarations, let domain, let parameters):
            let operation = operators[index]
            let operationBody = parts.removeLast()
            let kind = operation.evaluatesArgumentsEagerly ? "swiftLocal" : "local"
            let declaration = "\(kind)(\(operation.name),[\(parameters.joined(separator: ","))],\(domain),\(operationBody))"
            tasks.append(.letOperators(operators, index: index + 1, body: body, environment: environment, declarations: declarations + [declaration]))
        case .expression(let expression, let environment):
            switch expression {
            case .add(let lhs, let rhs): schedule("add", [lhs, rhs], environment: environment)
            case .subtract(let lhs, let rhs): schedule("subtract", [lhs, rhs], environment: environment)
            case .multiply(let lhs, let rhs): schedule("multiply", [lhs, rhs], environment: environment)
            case .divide(let lhs, let rhs): schedule("divide", [lhs, rhs], environment: environment)
            case .modulo(let lhs, let rhs): schedule("modulo", [lhs, rhs], environment: environment)
            case .swiftQuotient(let lhs, let rhs): schedule("swiftQuotient", [lhs, rhs], environment: environment)
            case .swiftRemainder(let lhs, let rhs): schedule("swiftRemainder", [lhs, rhs], environment: environment)
            case .integerDivide(let lhs, let rhs): schedule("integerDivide", [lhs, rhs], environment: environment)
            case .equal(let lhs, let rhs): schedule("equal", [lhs, rhs], environment: environment)
            case .notEqual(let lhs, let rhs): schedule("notEqual", [lhs, rhs], environment: environment)
            case .lessThan(let lhs, let rhs): schedule("lessThan", [lhs, rhs], environment: environment)
            case .lessOrEqual(let lhs, let rhs): schedule("lessOrEqual", [lhs, rhs], environment: environment)
            case .greaterThan(let lhs, let rhs): schedule("greaterThan", [lhs, rhs], environment: environment)
            case .greaterOrEqual(let lhs, let rhs): schedule("greaterOrEqual", [lhs, rhs], environment: environment)
            case .in(let lhs, let rhs): schedule("in", [lhs, rhs], environment: environment)
            case .subset(let lhs, let rhs): schedule("subset", [lhs, rhs], environment: environment)
            case .union(let lhs, let rhs): schedule("union", [lhs, rhs], environment: environment)
            case .intersection(let lhs, let rhs): schedule("intersection", [lhs, rhs], environment: environment)
            case .setDifference(let lhs, let rhs): schedule("difference", [lhs, rhs], environment: environment)
            case .integerRange(let lhs, let rhs): schedule("integerRange", [lhs, rhs], environment: environment)
            case .tupleDynamicAccess(let lhs, let rhs): schedule("tupleDynamicAccess", [lhs, rhs], environment: environment)
            case .tupleAppend(let lhs, let rhs): schedule("tupleAppend", [lhs, rhs], environment: environment)
            case .tupleConcatenate(let lhs, let rhs): schedule("tupleConcat", [lhs, rhs], environment: environment)
            case .tupleRemoving(let tuple, let index): schedule("tupleRemove", [tuple, index], environment: environment)
            case .tuplePrefix(let tuple, let length): schedule("tuplePrefix", [tuple, length], environment: environment)
            case .tupleReplacing(let tuple, let index, let value): schedule("tupleReplace", [tuple, index, value], environment: environment)
            case .tupleSwapping(let tuple, let first, let second): schedule("tupleSwap", [tuple, first, second], environment: environment)
            case .sequenceSelect(let sequence, let binder, let predicate):
                tasks.append(.bind(.sequenceSelect, variable: binder, body: predicate, environment: environment))
                tasks.append(.expression(sequence, environment: environment))
            case .functionApply(let lhs, let rhs): schedule("apply", [lhs, rhs], environment: environment)
            case .setSum(let lhs, let rhs): schedule("sum", [lhs, rhs], environment: environment)
            case .functionSet(let lhs, let rhs): schedule("functionSet", [lhs, rhs], environment: environment)
            case .randomSubset(let count, let domain): schedule("randomSubset", [count, domain], environment: environment)
            case .randomElement(let domain): schedule("randomElement", [domain], environment: environment)
            case .assertView(let value, let shape): schedule("assertView[\(shape)]", [value], environment: environment)
            case .negate(let value): schedule("negate", [value], environment: environment)
            case .nextState(let value): schedule("nextState", [value], environment: environment)
            case .stutteringStep(let value, let predicate): schedule("stutteringStep", [value, predicate], environment: environment)
            case .not(let value): schedule("not", [value], environment: environment)
            case .cardinality(let value): schedule("cardinality", [value], environment: environment)
            case .powerSet(let value): schedule("powerSet", [value], environment: environment)
            case .sequenceSet(let value): schedule("sequenceSet", [value], environment: environment)
            case .unionAll(let value): schedule("unionAll", [value], environment: environment)
            case .tupleLength(let value): schedule("tupleLength", [value], environment: environment)
            case .tupleHead(let value): schedule("tupleHead", [value], environment: environment)
            case .tupleTail(let value): schedule("tupleTail", [value], environment: environment)
            case .domain(let value): schedule("domain", [value], environment: environment)
            case .sequenceFromSet(let value): schedule("sequence", [value], environment: environment)
            case .sequenceFromFunction(let value): schedule("sequenceFromFunction", [value], environment: environment)
            case .ifThenElse(let condition, let then, let otherwise):
                schedule("if", [condition, then, otherwise], environment: environment)
            case .and, .or:
                let operation: String
                if case .and = expression { operation = "and" } else { operation = "or" }
                var remaining = [expression]
                var operands: [StateExpr] = []
                while let candidate = remaining.popLast() {
                    switch (operation, candidate) {
                    case ("and", .and(let lhs, let rhs)), ("or", .or(let lhs, let rhs)):
                        remaining.append(rhs)
                        remaining.append(lhs)
                    default:
                        operands.append(candidate)
                    }
                }
                schedule(operands, environment: environment) { "\(operation)[\($0.joined(separator: ","))]" }
            case .sourceIssue(let issue): parts.append("sourceIssue(\(issue))")
            case .value(let value): parts.append("value(\(typeValueKey(value)))")
            case .integerSet: parts.append("integerSet")
            case .stringSet: parts.append("stringSet")
            case .typeParameterValues(let name): parts.append("typeParameterValues(\(name))")
            case .variable(let name): parts.append("var(\(environment[name] ?? name))")
            case .parameter(let reference): parts.append("parameter(\(reference.name))")
            case .checkingRegister(let reference): parts.append("checkingRegister(\(reference.name))")
            case .checkingLevel: parts.append("checkingLevel")
            case .checkingDiameter: parts.append("checkingDiameter")
            case .setCheckingRegister(let reference, let value):
                schedule([value], environment: environment) { "setCheckingRegister(\(reference.name),\($0[0]))" }
            case .processLocalFamily(let name): parts.append("processLocalFamily(\(environment[name] ?? name))")
            case .currentProcess: parts.append("currentProcess")
            case .programCounter: parts.append("programCounter")
            case .procedureStack: parts.append("procedureStack")
            case .controlLocation(let reference):
                parts.append("control(\(reference.owner?.canonicalEncoding ?? "source"),\(reference.sourceName))")
            case .setLiteral(let values):
                schedule(values, environment: environment) { "set[\($0.sorted().joined(separator: ","))]" }
            case .typedEmptySet(let element):
                parts.append(typeKeyNode("typedEmptySet", [nativeTypeKey(element.type)]))
            case .setFilter(let set, let variable, let predicate):
                tasks.append(.bind(.filter, variable: variable, body: predicate, environment: environment))
                tasks.append(.expression(set, environment: environment))
            case .setMap(let mapped, let variable, let set):
                tasks.append(.bind(.map, variable: variable, body: mapped, environment: environment))
                tasks.append(.expression(set, environment: environment))
            case .tupleLiteral(let values):
                schedule(values, environment: environment) { "tuple[\($0.joined(separator: ","))]" }
            case .tupleAccess(let tuple, let index):
                schedule([tuple], environment: environment) { "tupleAccess(\($0[0]),\(index))" }
            case .recordLiteral(let fields):
                let names = fields.fields.map(\.name)
                schedule(fields.fields.map(\.value), environment: environment) { values in
                    "record\(fields.nativeType.map { "<\(nativeTypeKey($0))>" } ?? "")[\(zip(names, values).map { "\($0):\($1)" }.joined(separator: ","))]"
                }
            case .recordAccess(let record, let field):
                schedule([record], environment: environment) { "recordAccess(\($0[0]),\(field))" }
            case .functionLiteral(let domain, let variable, let body):
                tasks.append(.bind(.function, variable: variable, body: body, environment: environment))
                tasks.append(.expression(domain, environment: environment))
            case .except(let function, let keyExpression, let value):
                schedule("except", [function, keyExpression, value], environment: environment)
            case .caseExpr(let cases, let fallback):
                let expressions = cases + (fallback.map { [$0] } ?? [])
                schedule(expressions, environment: environment) { values in
                    let caseValues = values.prefix(cases.count).joined(separator: ",")
                    let fallbackValue = fallback == nil ? "none" : values[cases.count]
                    return "case[\(caseValues)]/\(fallbackValue)"
                }
            case .forAll(let set, let variable, let predicate):
                tasks.append(.bind(.forall, variable: variable, body: predicate, environment: environment))
                tasks.append(.expression(set, environment: environment))
            case .exists(let set, let variable, let predicate):
                tasks.append(.bind(.exists, variable: variable, body: predicate, environment: environment))
                tasks.append(.expression(set, environment: environment))
            case .choose(let set, let variable, let predicate, let preferredType):
                tasks.append(.bind(.choose(preferredType), variable: variable, body: predicate, environment: environment))
                tasks.append(.expression(set, environment: environment))
            case .enabledAction(let name, let argument):
                if let argument { schedule("enabled[\(name)]", [argument], environment: environment) }
                else { parts.append("enabled(\(name))") }
            case .printReturning(let value, let result):
                schedule([value, result], environment: environment) { "print(\($0[0]),\($0[1]))" }
            case .printT(let value):
                schedule([value], environment: environment) { "printT(\($0[0]))" }
            case .foldFunction(let operation, let initial, let sequence, let direction):
                let (parameters, extended) = allocate(operation.parameters, environment: environment)
                tasks.append(.finish(3) {
                    let name = direction == .left ? "reduce" : "fold"
                    return "\(name)([\(parameters.joined(separator: ","))],\($0.joined(separator: ",")))"
                })
                tasks.append(.expression(sequence, environment: environment))
                tasks.append(.expression(initial, environment: environment))
                tasks.append(.expression(operation.body, environment: extended))
            case .operatorApplication(let operation, let arguments):
                tasks.append(.finish(arguments.count + 1) { values in
                    "apply(\(values[0]),[\(values.dropFirst().joined(separator: ","))])"
                })
                for argument in arguments.reversed() {
                    tasks.append(.formalArgument(argument, environment: environment))
                }
                tasks.append(.formalOperator(operation, environment: environment, style: .operation))
            case .recursiveCall(let name, let arguments):
                schedule(arguments, environment: environment) {
                    "recursive(\(name),\($0.joined(separator: ",")))"
                }
            case .letValue(let name, let value, let body), .swiftLetValue(let name, let value, let body):
                tasks.append(.bind(.letValue(eager: expression.isSwiftLetValue), variable: name, body: body, environment: environment))
                tasks.append(.expression(value, environment: environment))
            case .variantSwitch(let subject, let arms):
                var descriptions: [String] = []
                var bodies: [(StateExpr, [String: String])] = []
                for arm in arms {
                    let (canonical, extended) = allocate(arm.bindings.compactMap { $0 }, environment: environment)
                    var names = canonical.makeIterator()
                    let bound = arm.bindings.map { $0 == nil ? "_" : names.next()! }
                    descriptions.append("\(arm.caseName)\(arm.labels.map { "{\($0.joined(separator: ","))}" } ?? "")"
                        + "(\(bound.joined(separator: ",")))")
                    bodies.append((arm.body, extended))
                }
                tasks.append(.finish(arms.count + 1) { values in
                    "variantSwitch(\(values[0]),[\(zip(descriptions, values.dropFirst()).map { "\($0):\($1)" }.joined(separator: ","))])"
                })
                for (body, extended) in bodies.reversed() { tasks.append(.expression(body, environment: extended)) }
                tasks.append(.expression(subject, environment: environment))
            case .letIn(let operators, let body):
                tasks.append(.letOperators(
                    operators,
                    index: 0,
                    body: body,
                    environment: environment,
                    declarations: []
                ))
            }
        }
    }
    return parts.joined()
}
