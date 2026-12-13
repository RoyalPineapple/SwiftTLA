import TLAPlusSyntax

private enum StateRenderingTask {
    case expression(CompiledExpression)
    case operand(CompiledExpression)
    case construct(CompiledOperation, start: Int)
    case application(TLAExpressionSource, start: Int, explicitEmptyList: Bool)
    case finishSignedArithmetic(dividend: String, divisor: String, start: Int)
    case finishOperand(start: Int)
    case finishSet(start: Int)
    case checkedView(FormalValueShape, sourceType: CompiledValueType, start: Int)
    case formalArgument(CompiledFormalCallArgument)
    case formalOperator(CompiledFormalOperator)
    case localOperator(CompiledOperatorDefinition)
    case source(TLAExpressionSource)
    case text(String)
}

private enum ActionRenderingTask {
    case expression(CompiledActionExpr)
    case assemble(CompoundActionSyntax, start: Int)
    case text(String)
}

private enum CompoundActionSyntax {
    case junction(ExprSyntax.Operator)
    case conditional
    case definition(String)
    case existential(String)

    func construct(_ parts: ArraySlice<TLAExpressionSource>) throws -> ExprSyntax? {
        // A complete span alternates delimiter fragments and operand nodes. A
        // child that needed multiple fragments leaves the span in its original layout.
        let offsets: [Int]
        if case .conditional = self {
            guard parts.count == 7 else { return nil }
            offsets = [1, 3, 5]
        } else {
            guard parts.count == 5 else { return nil }
            offsets = [1, 3]
        }
        let nodes = offsets.compactMap { parts[parts.startIndex + $0].expression }
        guard nodes.count == offsets.count else { return nil }
        switch self {
        case .junction(let operation):
            return ExprSyntax.retainingInfix(nodes[0], operation, nodes[1]).map(ExprSyntax.parentheses)
        case .conditional:
            return .parentheses(IfThenElseExprSyntax(condition: nodes[0], thenExpression: .parentheses(nodes[1]),
                elseExpression: .parentheses(nodes[2])).expression)
        case .definition(let name):
            let definition = try OperatorDeclSyntax(name, body: nodes[0])
            return try .parentheses(LetInExprSyntax(definitions: [definition], body: nodes[1]).expression)
        case .existential(let name):
            let binding = try QuantifierBindingSyntax(names: [IdentifierSyntax(validating: name)], domain: nodes[0])
            return try .parentheses(QuantifiedExprSyntax(.existential, bindings: [binding], body: nodes[1]).expression)
        }
    }
}

private struct CheckedCallDefinition {
    let name: String
    let declaration: String
    let sites: [CheckedCallSite]
    let stateCaptures: [VariableID]
}

private final class CheckedCallDefinitions {
    var definitions: [ResolvedFunctionID: CheckedCallDefinition] = [:]
    var emitted: Set<ResolvedFunctionID> = []
    var unavailable: Set<ResolvedFunctionID> = []
}

private struct CheckedCallOutcome {
    let call: String
    let local: String
    let sites: [CheckedCallSite]
    let argumentSites: [OrderedEvaluationSite]

    var successPrefix: String {
        argumentSites.map { "(IF \($0.guard_) THEN " }.joined()
            + "(LET \(local) == \(call) IN IF \(local).site = 0 THEN ("
    }
    var successSuffix: String { ") ELSE FALSE)" + String(repeating: " ELSE FALSE)", count: argumentSites.count) }

    var evaluationSites: [OrderedEvaluationSite] {
        argumentSites + sites.enumerated().map { $0.element.observation(call, site: $0.offset + 1) }
    }
}

private enum CheckedCallSite {
    case choice
    case divisionByZero
    case arithmetic(NativeMachineEvaluationError.IntegerOperation)

    func observation(_ outcome: String, site: Int) -> OrderedEvaluationSite {
        let guard_ = "(\(outcome).site # \(site))"
        switch self {
        case .choice:
            return .choice(guard_: guard_)
        case .divisionByZero:
            return .divisionByZero(guard_: guard_, divisor: "\(outcome).operands")
        case .arithmetic(let operation):
            return .arithmetic(operation: operation, guard_: guard_, operands: "\(outcome).operands")
        }
    }
}

private enum OrderedEvaluationSite {
    case choice(guard_: String)
    case noMatchingCase(guard_: String)
    case arithmetic(operation: NativeMachineEvaluationError.IntegerOperation, guard_: String, operands: String)
    case divisionByZero(guard_: String, divisor: String)
    case negativeModuloDivisor(guard_: String, divisor: String)
    case functionArgumentOutsideDomain(guard_: String)
    case sequenceIndexOutOfBounds(guard_: String, operands: String)
    case emptySequence(guard_: String)

    var guard_: String {
        switch self {
        case .choice(let guard_), .noMatchingCase(let guard_), .arithmetic(_, let guard_, _),
             .divisionByZero(let guard_, _), .negativeModuloDivisor(let guard_, _),
             .functionArgumentOutsideDomain(let guard_),
             .sequenceIndexOutOfBounds(let guard_, _),
             .emptySequence(let guard_): guard_
        }
    }

    var operands: String? {
        switch self {
        case .arithmetic(_, _, let operands), .sequenceIndexOutOfBounds(_, let operands),
             .divisionByZero(_, let operands), .negativeModuloDivisor(_, let operands): operands
        default: nil
        }
    }

    func observingFoldCell(_ cell: String, site: Int) -> Self {
        let guard_ = "(\(cell).site # \(site))"
        let operands = "\(cell).operands"
        switch self {
        case .choice: return .choice(guard_: guard_)
        case .noMatchingCase: return .noMatchingCase(guard_: guard_)
        case .arithmetic(let operation, _, _):
            return .arithmetic(operation: operation, guard_: guard_, operands: operands)
        case .divisionByZero: return .divisionByZero(guard_: guard_, divisor: operands)
        case .negativeModuloDivisor: return .negativeModuloDivisor(guard_: guard_, divisor: operands)
        case .functionArgumentOutsideDomain: return .functionArgumentOutsideDomain(guard_: guard_)
        case .sequenceIndexOutOfBounds: return .sequenceIndexOutOfBounds(guard_: guard_, operands: operands)
        case .emptySequence: return .emptySequence(guard_: guard_)
        }
    }

    func selected(by predicate: String, whenTrue: Bool) -> Self {
        let guarded = whenTrue
            ? "(IF \(predicate) THEN \(guard_) ELSE TRUE)"
            : "(IF \(predicate) THEN TRUE ELSE \(guard_))"
        switch self {
        case .choice: return .choice(guard_: guarded)
        case .noMatchingCase: return .noMatchingCase(guard_: guarded)
        case .arithmetic(let operation, _, let operands):
            return .arithmetic(operation: operation, guard_: guarded, operands: operands)
        case .divisionByZero(_, let divisor):
            return .divisionByZero(guard_: guarded, divisor: divisor)
        case .negativeModuloDivisor(_, let divisor):
            return .negativeModuloDivisor(guard_: guarded, divisor: divisor)
        case .functionArgumentOutsideDomain:
            return .functionArgumentOutsideDomain(guard_: guarded)
        case .sequenceIndexOutOfBounds(_, let operands):
            return .sequenceIndexOutOfBounds(guard_: guarded, operands: operands)
        case .emptySequence:
            return .emptySequence(guard_: guarded)
        }
    }
}

private struct DirectFoldOutcome {
    let name: String
    let cell: String
    let inputs: [OrderedEvaluationSite]
    let combinations: [OrderedEvaluationSite]

    var value: String { "\(name).value" }

    func bind(_ body: String) -> String {
        "(LET \(name) == \(cell) IN \(body))"
    }

    private func reachedScope(otherwise: String) -> (prefix: String, suffix: String) {
        let guards = inputs.map { "(IF \($0.guard_) THEN " }.joined()
        let suffix = ")" + String(repeating: " ELSE \(otherwise))", count: inputs.count)
        return (guards + "(LET \(name) == \(cell) IN ", suffix)
    }

    func reached(_ body: String, otherwise: String = "FALSE") -> String {
        let scope = reachedScope(otherwise: otherwise)
        return scope.prefix + body + scope.suffix
    }

    func successScope(otherwise: String = "FALSE") -> (prefix: String, suffix: String) {
        let scope = reachedScope(otherwise: otherwise)
        return (scope.prefix + "(IF \(name).site = 0 THEN ", " ELSE \(otherwise))" + scope.suffix)
    }

    func onSuccess(_ body: String, otherwise: String = "FALSE") -> String {
        let scope = successScope(otherwise: otherwise)
        return scope.prefix + body + scope.suffix
    }
}

enum RenderedEvaluationFailureKind {
    case noMatchingCase
    case overflow(NativeMachineEvaluationError.IntegerOperation)
    case divisionByZero
    case negativeModuloDivisor
    case functionArgumentOutsideDomain
    case sequenceIndexOutOfBounds
    case emptySequence
}

package struct AlternativeFailureRegion {
    fileprivate typealias Binding = (binder: BinderID, target: VariableID)

    package let armOrdinal: Int
    fileprivate var observesWholeAction = false
    fileprivate let body: CompiledActionExpr
    package let sharedBindingCount: Int
    fileprivate let selector: CompiledExpression?
    fileprivate let entryGuard: CompiledExpression?
    package let bindings: [(binder: BinderID, target: VariableID)]

    package func sharedIndex(of site: BinderID) -> Int? {
        bindings.indices.prefix(sharedBindingCount).first { bindings[$0].binder == site }
    }

    package func index(of site: BinderID) -> Int? {
        bindings.indices.dropFirst(sharedBindingCount).first { bindings[$0].binder == site }
    }
}

package extension CompiledActionExpr {
    var orderedAlternativeFailureRegions: [AlternativeFailureRegion] {
        let flat = alternativeFailureRegions()
        return flat.isEmpty ? nestedAlternativeFailureRegions(counter: nil) : flat
    }

    func orderedAlternativeFailureRegions(afterControlGuardOf counter: VariableID?) -> [AlternativeFailureRegion] {
        guard let counter,
              case .and(.guard_(let entry), let choice) = self,
              entry.operation == .equal, entry.children.count == 2,
              entry.children[0].operation == .stateVariable(counter),
              case .controlLocation = entry.children[1].operation else {
            return orderedAlternativeFailureRegions
        }
        if case .ifElse = choice {
            let flat = choice.alternativeFailureRegions(entryGuard: entry, counter: counter)
            if !flat.isEmpty { return flat }
        }
        return choice.nestedAlternativeFailureRegions(counter: counter)
    }

    private func alternativeFailureRegions(entryGuard: CompiledExpression? = nil, counter: VariableID? = nil)
        -> [AlternativeFailureRegion] {
        typealias Definition = (binder: BinderID, value: CompiledExpression)

        func splitDefinitions(_ body: CompiledActionExpr) -> ([Definition], CompiledActionExpr) {
            var definitions: [Definition] = []
            var remainder = body
            while case .define(let binder, let value, let next) = remainder {
                definitions.append((binder, value))
                remainder = next
            }
            return (definitions, remainder)
        }
        func isIntValue(_ value: CompiledExpression) -> Bool {
            switch value.operation {
            case .value(.integer), .stateVariable, .boundValue:
                return value.resultType == .int && value.children.isEmpty
            default:
                return false
            }
        }
        func isBoolValue(_ value: CompiledExpression) -> Bool {
            switch value.operation {
            case .value(.boolean), .stateVariable, .boundValue:
                return value.resultType == .bool && value.children.isEmpty
            default:
                return false
            }
        }
        var choice = self
        while case .define(_, _, let body) = choice { choice = body }
        let branches: (CompiledActionExpr, CompiledActionExpr, CompiledExpression?)
        switch choice {
        case .or(let first, let second):
            branches = (first, second, nil)
        case .ifElse(let condition, let first, let second):
            guard condition.resultType == .bool,
                  condition.operation == .lessThan || condition.operation == .equal,
                  condition.children.count == 2, condition.children.allSatisfy(isIntValue) else { return [] }
            branches = (first, second, condition)
        default:
            return []
        }
        let (left, right, selector) = branches
        let (prefix, _) = splitDefinitions(self)

        func isFailureSite(_ value: CompiledExpression) -> Bool {
            guard value.isObservedAlternativeIntegerOperation else { return false }
            return selector == nil ? value.operation != .add : value.operation == .add
        }
        func isSupported(_ value: CompiledExpression) -> Bool {
            if isIntValue(value) { return true }
            if selector == nil {
                return isFailureSite(value) && value.children.count == 2 && value.children.allSatisfy(isIntValue)
            }
            if isBoolValue(value) { return true }
            var pending = [value]
            while let part = pending.popLast() {
                if isIntValue(part) { continue }
                guard isFailureSite(part), part.children.count == 2 else { return false }
                pending.append(contentsOf: part.children)
            }
            return true
        }
        // Branchwise alternatives retain their total shared-prefix profile.
        let sharedCanFail: Bool
        if selector != nil {
            guard prefix.allSatisfy({ isSupported($0.value) }) else { return [] }
            sharedCanFail = prefix.contains { isFailureSite($0.value) }
        } else {
            guard prefix.allSatisfy({ isIntValue($0.value) }) else { return [] }
            sharedCanFail = false
        }

        func withPrefix(_ body: CompiledActionExpr) -> CompiledActionExpr {
            prefix.reversed().reduce(body) { rest, definition in
                .define(definition.binder, definition.value, rest)
            }
        }
        func arm(_ body: CompiledActionExpr, ordinal: Int) -> (region: AlternativeFailureRegion, canFail: Bool)? {
            let (local, frame) = splitDefinitions(body)
            guard local.allSatisfy({ isSupported($0.value) }) else { return nil }
            let canFail = local.contains { isFailureSite($0.value) }
            guard selector != nil || canFail else { return nil }

            var pending = [frame]
            var targets: [BinderID: VariableID] = [:]
            while let part = pending.popLast() {
                switch part {
                case .and(let left, let right):
                    pending.append(right)
                    pending.append(left)
                case .assign(let target, let value) where target == counter:
                    guard value.children.isEmpty else { return nil }
                    switch value.operation {
                    case .controlLocation: break
                    case .stateVariable(let id) where id == target: break
                    default: return nil
                    }
                case .assign(let target, let value) where isIntValue(value) || (selector != nil && isBoolValue(value)):
                    if case .boundValue(let binder) = value.operation {
                        guard targets.updateValue(target, forKey: binder) == nil else { return nil }
                    }
                case .guard_(let condition) where condition.children.isEmpty &&
                    (condition.operation == .value(.boolean(true))
                     || (entryGuard != nil && condition.operation == .value(.boolean(false)))):
                    break
                case .unchanged:
                    break
                default:
                    return nil
                }
            }
            let definitions = (prefix + local).map(\.binder)
            guard Set(definitions).count == definitions.count else { return nil }
            var mapped: [AlternativeFailureRegion.Binding] = []
            for binder in definitions {
                let terminal = targets[binder]
                guard let target = binder.displacedAssignmentTarget ?? terminal,
                      terminal == nil || terminal == target else { return nil }
                mapped.append((binder, target))
            }
            return (.init(armOrdinal: ordinal, body: withPrefix(body), sharedBindingCount: prefix.count,
                          selector: selector, entryGuard: entryGuard, bindings: mapped), canFail)
        }
        guard let first = arm(left, ordinal: 0), let second = arm(right, ordinal: 1),
              sharedCanFail || first.canFail || second.canFail,
              Set(first.region.bindings.dropFirst(prefix.count).map(\.binder))
                .isDisjoint(with: second.region.bindings.dropFirst(prefix.count).map(\.binder)),
              first.region.bindings.prefix(prefix.count)
                .elementsEqual(second.region.bindings.prefix(prefix.count),
                    by: { $0.binder == $1.binder && $0.target == $1.target })
        else { return [] }
        return [first.region, second.region]
    }
    // The flat adapter keeps its existing arm identities. For a nested fork,
    // number its scoped arms when visiting each choice, before visiting its children.
    private func nestedAlternativeFailureRegions(counter: VariableID?) -> [AlternativeFailureRegion] {
        typealias Definition = (binder: BinderID, value: CompiledExpression, arm: Int?)
        var nextArm = 0
        var sawNestedFork = false
        var regions: [AlternativeFailureRegion] = []
        var sites: [BinderID: Int] = [:]

        func isScalar(_ value: CompiledExpression) -> Bool {
            guard value.children.isEmpty, value.resultType == .int || value.resultType == .bool else { return false }
            switch value.operation {
            case .value(.integer), .value(.boolean), .stateVariable, .boundValue: return true
            default: return false
            }
        }

        func isScalarTest(_ value: CompiledExpression) -> Bool {
            guard value.resultType == .bool else { return false }
            if isScalar(value) { return true }
            return (value.operation == .lessThan || value.operation == .equal)
                && value.children.count == 2
                && value.children.allSatisfy { $0.resultType == .int && isScalar($0) }
        }

        func isAssignmentValue(_ value: CompiledExpression) -> Bool {
            var pending = [value]
            while let part = pending.popLast() {
                if isScalar(part) { continue }
                guard part.isObservedAlternativeIntegerOperation, part.children.count == 2 else { return false }
                pending.append(contentsOf: part.children)
            }
            return true
        }

        func retain(_ frame: CompiledActionExpr, definitions: [Definition]) -> Bool {
            var pending = [frame]
            var targets: [BinderID: VariableID] = [:]
            while let part = pending.popLast() {
                switch part {
                case .and(let left, let right):
                    pending.append(right)
                    pending.append(left)
                case .assign(let target, let value) where target == counter:
                    guard value.children.isEmpty else { return false }
                    switch value.operation {
                    case .controlLocation: break
                    case .stateVariable(let id) where id == target: break
                    default: return false
                    }
                case .assign(let target, let value) where isScalar(value):
                    if case .boundValue(let binder) = value.operation,
                       targets.updateValue(target, forKey: binder) != nil { return false }
                case .guard_(let test) where test.children.isEmpty && test.booleanConstant != nil:
                    break
                case .unchanged:
                    break
                default:
                    return false
                }
            }
            var bindings: [AlternativeFailureRegion.Binding] = []
            for definition in definitions {
                let terminal = targets[definition.binder]
                guard let target = definition.binder.displacedAssignmentTarget ?? terminal,
                      terminal == nil || terminal == target else { return false }
                bindings.append((definition.binder, target))
                guard definition.value.isObservedAlternativeIntegerOperation else { continue }
                if let index = sites[definition.binder] {
                    let previous = regions[index]
                    guard previous.bindings.elementsEqual(bindings, by: { $0.binder == $1.binder && $0.target == $1.target }),
                          previous.armOrdinal == (definition.arm ?? 0) else { return false }
                } else {
                    sites[definition.binder] = regions.count
                    regions.append(.init(armOrdinal: definition.arm ?? 0, observesWholeAction: true, body: self,
                        sharedBindingCount: definition.arm == nil ? bindings.count : 0,
                        selector: nil, entryGuard: nil, bindings: bindings))
                }
            }
            return true
        }

        var pending: [(node: CompiledActionExpr, definitions: [Definition], arm: Int?)] = [(self, [], nil)]
        while let (node, definitions, arm) = pending.popLast() {
            let first: CompiledActionExpr
            let second: CompiledActionExpr
            switch node {
            case .define(let binder, let value, let body):
                guard isAssignmentValue(value) else { return [] }
                pending.append((body, definitions + [(binder, value, arm)], arm))
                continue
            case .and(.guard_(let condition), let body) where isScalarTest(condition):
                pending.append((body, definitions, arm))
                continue
            case .ifElse(let condition, let yes, let no):
                guard isScalarTest(condition) else { return [] }
                (first, second) = (yes, no)
            case .or(let left, let right):
                (first, second) = (left, right)
            default:
                guard retain(node, definitions: definitions) else { return [] }
                continue
            }
            sawNestedFork = sawNestedFork || arm != nil
            pending.append((second, definitions, nextArm + 1))
            pending.append((first, definitions, nextArm))
            nextArm += 2
        }
        return sawNestedFork ? regions : []
    }

}

package extension CompiledExpression {
    var isObservedAlternativeIntegerOperation: Bool {
        resultType == .int && [.add, .divide, .integerDivide, .modulo, .swiftQuotient, .swiftRemainder].contains(operation)
    }
}

private struct FailureDefinition {
    let binder: BinderID
    let value: CompiledExpression
    let defined: String?
    let fold: DirectFoldOutcome?
    let failures: [RenderedEvaluationFailure]
}

struct RenderedEvaluationFailure {
    let predicate: String
    let operands: String?
    let kind: RenderedEvaluationFailureKind
    let rhsBindingsBefore: [(name: String, value: String)]?
    let observedBinding: BinderID?

    init(predicate: String, operands: String?, kind: RenderedEvaluationFailureKind,
         rhsBindingsBefore: [(name: String, value: String)]? = nil, observedBinding: BinderID? = nil) {
        self.predicate = predicate
        self.operands = operands
        self.kind = kind
        self.rhsBindingsBefore = rhsBindingsBefore
        self.observedBinding = observedBinding
    }
}

func renderRHSBindingPrefix(_ prefix: [(name: String, value: String)], projecting: [String]? = nil) -> String {
    let values = "<<\((projecting ?? prefix.map(\.name)).joined(separator: ", "))>>"
    return prefix.reversed().reduce(values) { body, binding in
        "(LET \(binding.name) == \(binding.value) IN \(body))"
    }
}

private enum FiniteCandidateMembers {
    case unavailable
    case values([CompiledValue])

    var values: [CompiledValue]? {
        if case .values(let members) = self { return members }
        return nil
    }
}

private final class FiniteCandidateCache {
    var members: [CompiledExpression: FiniteCandidateMembers] = [:]
    var usesStringOrder = false
    var usesFoldRight = false
}

/// Module-local operators over one operand. Keep the whole predicate, including field order,
/// in the key: equal field names alone do not describe the same checked view.
final class ShapeOperators {
    private var occupied: Set<String>
    private var names: [[UInt8]: String] = [:]
    private(set) var definitions: [String] = []
    let parameter: String

    init(reserving names: Set<String>) {
        occupied = names
        var local = "value"
        while names.contains(local) { local += "_" }
        parameter = local
    }

    func reference(named stem: String, predicate: String, operand: String) -> String {
        let key = Array(predicate.utf8)
        if let name = names[key] { return "\(name)(\(operand))" }
        var name = stem
        var suffix = 1
        while !occupied.insert(name).inserted {
            suffix += 1
            name = "\(stem)\(suffix)"
        }
        names[key] = name
        definitions.append("LOCAL \(name)(\(parameter)) == \(predicate)")
        return "\(name)(\(operand))"
    }
}

/// A diagnostic operator may refer to exactly the lexical bindings visible at its call.
struct CandidateFailureScope {
    private struct Projection: Hashable {
        let choice: BinderID
        let site: Int?
    }

    private let resolve: (Projection, String, Int) throws -> String

    init(action: CompiledAction, declare: @escaping ([BinderID], String) throws -> String) {
        let parameters = action.guardOutlining?.choiceParameters ?? [:]
        var calls: [Projection: String] = [:]
        self.resolve = { projection, predicate, uses in
            if let call = calls[projection] { return call }
            guard let captures = parameters[projection.choice], uses > 1 else { return predicate }
            let bytes = predicate.utf8.count
            guard bytes >= 128, bytes > (1_024 - 1) / (uses - 1) else { return predicate }
            let call = try declare(captures, predicate)
            calls[projection] = call
            return call
        }
    }

    func reference(_ predicate: String, choice: BinderID, site: Int? = nil, uses: Int = 0) throws -> String {
        try resolve(Projection(choice: choice, site: site), predicate, uses)
    }
}

struct CompiledTLARenderer {
    let moduleName: String
    let reservedNames: Set<String>
    let layout: CompiledLayout
    let bindings: CompiledBindingTable
    let operators: CompiledOperators
    let actions: [CompiledAction]
    let functions: [ResolvedFunction]
    var enums: CompiledEnums = .init()
    var moduleNames: [String: String] = [:]
    var parameterDomains: [BinderID: CompiledExpression] = [:]
    var modelValueSymbols: [String: String] = [:]
    var groupTotalRecordFields = false
    var shapeOperators: ShapeOperators?
    var configuredInt64: ConfiguredInt64?
    /// Names the author gave to resolved functions. The owner reserves them against generated names.
    var functionNames: [ResolvedFunctionID: String] = [:]
    /// Functions whose definition is not written: an instance of the same definition with the same text
    /// carries the shared name.
    var functionsWithoutDefinition: Set<ResolvedFunctionID> = []
    /// Functions whose definition reads the state variables by name. Every other function takes the state
    /// it reads as extra parameters, so that a call can be written against substituted state names.
    var functionsReadingStateByName: Set<ResolvedFunctionID> = []
    /// Local functions written as a LET at the top of the definition that declares them.
    var localDefinitions = LocalDefinitionPlacement()
    /// Definitions with operator parameters written as the author did, when the program has a plan for them.
    var operatorParameters: OperatorParameterExport?
    /// The function whose definition is being written: a call through one of its operator parameters is `op(...)`.
    private var renderingFunction: ResolvedFunctionID?
    /// The local functions whose LET encloses the text being rendered.
    private var localsInScope: Set<ResolvedFunctionID> = []
    /// Captured parameters of a local function in place, read from its declaring function's binders.
    private var binderSubstitution: [BinderID: BinderID] = [:]

    var expressionOutlines = ExpressionOutlining()
    var outlineValues: [CompiledExpression: String] = [:]
    var outlinePrefix = ""
    var outlineParameters: [CompiledOperation: String] = [:]
    private(set) var outlineDefinitions: [String] = []

    // Keep private rendering state out of the initializer across Swift compiler versions.
    init(moduleName: String, reservedNames: Set<String>, layout: CompiledLayout, bindings: CompiledBindingTable,
         operators: CompiledOperators, actions: [CompiledAction], functions: [ResolvedFunction],
         enums: CompiledEnums = .init(), moduleNames: [String: String] = [:],
         parameterDomains: [BinderID: CompiledExpression] = [:], modelValueSymbols: [String: String] = [:],
         groupTotalRecordFields: Bool = false) {
        self.moduleName = moduleName
        self.reservedNames = reservedNames
        self.layout = layout
        self.bindings = bindings
        self.operators = operators
        self.actions = actions
        self.functions = functions
        self.enums = enums
        self.moduleNames = moduleNames
        self.parameterDomains = parameterDomains
        self.modelValueSymbols = modelValueSymbols
        self.groupTotalRecordFields = groupTotalRecordFields
    }

    mutating func install(_ plan: ExpressionOutlining, reserving names: Set<String>) throws {
        guard !plan.definitions.isEmpty else { return }
        var prefix = "__expr"
        while names.contains(where: { $0.hasPrefix(prefix) }) { prefix += "_" }
        let parameters = (0..<(plan.definitions.map { $0.inputs.count }.max() ?? 0)).map { "\(prefix)Arg\($0)" }
        var bodyRenderer = self
        for (index, definition) in plan.definitions.enumerated() {
            let inputs = parameters.prefix(definition.inputs.count)
            bodyRenderer.outlineParameters = Dictionary(uniqueKeysWithValues: zip(definition.inputs.map(\.operation), inputs))
            bodyRenderer.outlineValues.removeAll()
            var locals: [String] = []
            for (offset, binding) in definition.bindings.enumerated() {
                let name = "\(prefix)V\(offset)"
                locals.append("\(name) == \(try bodyRenderer.state(binding.value))")
                for use in binding.uses { bodyRenderer.outlineValues[use] = name }
            }
            var body = try bodyRenderer.state(definition.body)
            if !locals.isEmpty { body = "(LET \(locals.joined(separator: "\n     ")) IN \(body))" }
            outlineDefinitions.append("LOCAL \(prefix)\(index)(\(inputs.joined(separator: ", "))) == \(body)")
        }
        outlinePrefix = prefix
        expressionOutlines = plan
    }

    private(set) var guardCalls: [CompiledExpression: String] = [:]

    mutating func outlineGuards(for action: CompiledAction) throws -> [String] {
        guard let plan = action.guardOutlining else { return [] }
        var names = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(layout.declarations.map(\.name)).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName)).union(layout.actions.map(\.renderedName))
        var operators: [Int: String] = [:]
        var declarations: [String] = []
        func application(_ name: String, _ arguments: [BinderID]) throws -> String {
            try "\(name)(\(arguments.map(binderName).joined(separator: ", ")))"
        }
        for (index, definition) in plan.definitions.enumerated() where !definition.parameters.isEmpty {
            // A nullary TLC operator can be cached. A register guard must run at every reached use.
            var name = "__SwiftTLACheckingGuard\(action.id.ordinal)_\(index)"
            while !names.insert(name).inserted { name += "_" }
            operators[index] = name
            declarations.append(try "LOCAL \(application(name, definition.parameters)) == \(state(definition.predicate))")
        }
        for (site, call) in plan.calls {
            if let name = operators[call.definition] {
                guardCalls[site] = try application(name, call.arguments)
            }
        }
        return declarations
    }

    func guardPredicate(_ expression: CompiledExpression) throws -> String {
        try guardSource(expression).description
    }

    private func guardSource(_ expression: CompiledExpression) throws -> TLAExpressionSource {
        try guardCalls[expression].map(TLAExpressionSource.text) ?? stateSource(expression)
    }

    func checkingView(_ fragment: String) throws -> String {
        try configuredInt64?.checkingView(fragment) ?? fragment
    }
    private let finiteCandidateCache = FiniteCandidateCache()
    private let checkedCalls = CheckedCallDefinitions()

    func checkedCallDeclarations() -> [String] {
        checkedCalls.emitted.sorted { $0.ordinal < $1.ordinal }
            .compactMap { checkedCalls.definitions[$0]?.declaration }
    }

    func literal(_ value: CompiledValue) throws -> String {
        try literalSource(value).description
    }

    private func literalSource(_ value: CompiledValue) throws -> TLAExpressionSource {
        try .literal(RenderedSpecification.renamingModelValues(value.rendered(using: layout), names: modelValueSymbols))
    }

    func assumptions(_ behavior: CompiledBehavior) throws -> [String] {
        var result = try layout.parameters.map { parameter in
            guard let domain = behavior.parameterDomains[parameter.binder] else {
                throw CompilationDiagnostic(code: .unknownReference, stage: .rendering,
                    path: "parameters.\(parameter.reference.name).domain", expected: "a resolved domain", actual: "missing domain",
                    nextSafeAction: "Resolve the parameter domain before export.")
            }
            let name = try binderName(parameter.binder)
            if let integers = configuredInt64, domain.operation == .integerRange {
                let lower = try state(domain.children[0])
                let upper = try state(domain.children[1])
                return "ASSUME \(integers.lessOrEqual(lower, name)) /\\ \(integers.lessOrEqual(name, upper))"
            }
            if configuredInt64 != nil, case .value(.set(let members)) = domain.operation {
                let values = try members.sorted().map { member in
                    guard case .integer(let value) = member else {
                        throw CompiledValueType.diagnostic("rendering.int64", "expected an integer parameter domain")
                    }
                    return ConfiguredInt64.literal(value)
                }
                return "ASSUME \(name) \\in {\(values.joined(separator: ", "))}"
            }
            return "ASSUME \(name) \\in \(try state(domain))"
        }
        for register in layout.checkingRegisters {
            guard let initial = behavior.checkingRegisterInitializations[register.id] else {
                throw CompilationDiagnostic(code: .unknownReference, stage: .rendering,
                    path: "checkingRegisters.\(register.reference.name).initial",
                    expected: "a resolved initialization", actual: "missing initialization",
                    nextSafeAction: "Resolve the checking register initialization before export.")
            }
            result.append("ASSUME TLCSet(\(register.id.ordinal), \(try state(initial)))")
        }
        if let assume = behavior.assume {
            result.append("ASSUME \(try state(assume.expression))")
        }
        return result
    }

    func resolvedFunctionDefinitions(excluding excluded: Set<ResolvedFunctionID> = []) throws -> [String] {
        // A LAMBDA is written where it is passed.
        let lambdas = operatorParameters?.lambdas ?? []
        let written = functions.indices.map(ResolvedFunctionID.init(ordinal:)).filter { id in
            !functionsWithoutDefinition.contains(id) && localDefinitions.captures[id] == nil && !excluded.contains(id)
                && !lambdas.contains(id)
        }
        guard !written.isEmpty else { return [] }
        // TLA+ has no RECURSIVE operator with an operator parameter. Those definitions come first, each after the
        // ones it calls; they may call the recursive definitions, which the RECURSIVE line declares before them.
        let higherOrder = orderedByCalls(written.filter { operatorParameters?.signatures[$0] != nil })
        let recursive = written.filter { operatorParameters?.signatures[$0] == nil }
        let signatures = try recursive.map { id in
            let name = try resolvedFunctionName(id)
            let captures = try functionStateParameters(id)
            let parameters = functions[id.ordinal].parameters.count - (operatorParameters?.callbackCaptureCounts[id] ?? 0)
            let slots = Array(repeating: "_", count: parameters + captures.count).joined(separator: ", ")
            return name + (slots.isEmpty ? "" : "(\(slots))")
        }
        return try (signatures.isEmpty ? [] : ["RECURSIVE " + signatures.joined(separator: ", ")])
            + (higherOrder + recursive).map(resolvedFunctionDefinition)
    }

    /// The functions, each after every function in the list that it reaches through calls or the callbacks it passes.
    ///
    /// The listed functions take operator parameters, so none is recursive (`operatorParameterExport`), but the walk
    /// goes through functions outside the list, and those may be: a higher-order definition can call a recursive
    /// one. So the walk skips a call back into a function it has entered, where `PostOrderClosure` would stop at
    /// the first cycle, and it stays hand-written.
    private func orderedByCalls(_ ids: [ResolvedFunctionID]) -> [ResolvedFunctionID] {
        let members = Set(ids)
        var ordered: [ResolvedFunctionID] = []
        var visited: Set<ResolvedFunctionID> = []
        for start in ids.sorted(by: { $0.ordinal < $1.ordinal }) where !visited.contains(start) {
            // Post-order over the call graph: (function, whether its callees are done).
            var pending = [(start, false)]
            while let (current, expanded) = pending.popLast() {
                if expanded {
                    if members.contains(current) { ordered.append(current) }
                    continue
                }
                guard visited.insert(current).inserted else { continue }
                pending.append((current, true))
                for callee in exportedCallees(current).sorted(by: { $0.ordinal > $1.ordinal }) where !visited.contains(callee) {
                    pending.append((callee, false))
                }
            }
        }
        return ordered
    }

    /// The functions whose text a function's definition calls or holds: its callees, and the callbacks it passes.
    private func exportedCallees(_ id: ResolvedFunctionID) -> Set<ResolvedFunctionID> {
        let callees = functions[id.ordinal].callees
        return callees.union(callees.flatMap { operatorParameters?.arguments[$0]?.values.map { $0 } ?? [] })
    }

    func resolvedFunctionDefinition(_ id: ResolvedFunctionID) throws -> String {
        let name = try resolvedFunctionName(id)
        let function = functions[id.ordinal]
        var renderer = self
        renderer.renderingFunction = id
        var ownParameters = function.parameters
        // Values captured by a callback are read where its LAMBDA is written.
        ownParameters.removeLast(operatorParameters?.callbackCaptureCounts[id] ?? 0)
        if let captured = localDefinitions.captures[id] {
            // In place, the local reads its owner's binders where the lifted form took them as parameters.
            ownParameters.removeLast(captured.count)
            for (parameter, binder) in zip(function.parameters.suffix(captured.count), captured) {
                renderer.binderSubstitution[parameter.binder] = binderSubstitution[binder] ?? binder
            }
        }
        let locals = localDefinitions.locals[id] ?? []
        renderer.localsInScope.formUnion(locals)
        let captures = try renderer.functionStateParameters(id)
        let names = try captures.map { try renderer.stateCaptureName($0) }
        let substitutions = Dictionary(uniqueKeysWithValues: zip(captures, names))
        var parameterNames = try ownParameters.map { try renderer.binderName($0.binder) }
        if let slots = operatorParameters?.signatures[id] {
            parameterNames = try declaredParameters(slots, values: parameterNames) { parameter, arity in
                "\(try operatorParameters!.parameterName(parameter))(\(Array(repeating: "_", count: arity).joined(separator: ", ")))"
            }
        }
        let parameters = (parameterNames + names).joined(separator: ", ")
        let body = try renderer.state(function.body, stateNames: substitutions)
        var value = try function.domainGuard.map {
            "CASE \(try renderer.state($0, stateNames: substitutions)) -> (\(body))"
        } ?? body
        if !locals.isEmpty {
            let definitions = try locals.map { local in
                let definition = try renderer.resolvedFunctionDefinition(local)
                guard localDefinitions.recursive.contains(local) else { return definition }
                let slots = functions[local.ordinal].parameters.count - (localDefinitions.captures[local]?.count ?? 0)
                    - (operatorParameters?.callbackCaptureCounts[local] ?? 0)
                let declaration = "RECURSIVE \(try resolvedFunctionName(local))"
                    + (slots == 0 ? "" : "(" + Array(repeating: "_", count: slots).joined(separator: ", ") + ")")
                return declaration + "\n     " + definition
            }
            value = "(LET " + definitions.joined(separator: "\n     ") + " IN " + value + ")"
        }
        return name + (parameters.isEmpty ? "" : "(\(parameters))") + " == " + value
    }

    /// The declared parameters in order: each value parameter from `values`, each operator parameter from `operation`.
    private func declaredParameters<Value>(
        _ slots: [OperatorParameterExport.Slot], values: [Value], operation: (OperatorID, Int) throws -> Value
    ) throws -> [Value] {
        var remaining = values[...]
        var result: [Value] = []
        for slot in slots {
            switch slot {
            case .value:
                guard let value = remaining.popFirst() else {
                    throw CompiledValueType.diagnostic("rendering.operatorParameter", "missing value parameter")
                }
                result.append(value)
            case .operator(let parameter, let arity):
                result.append(try operation(parameter, arity))
            }
        }
        return result + remaining
    }

    /// The text of a callback passed at a call: the operator's name, or a LAMBDA with the body of its instance.
    private func callbackText(_ id: ResolvedFunctionID?, stateNames: [VariableID: String]) throws -> String {
        guard let id, let plan = operatorParameters else { throw missing("callback", 0) }
        let function = functions[id.ordinal]
        let own = plan.ownParameterCounts[id] ?? function.parameters.count
        if !plan.lambdas.contains(id), own == function.parameters.count, function.domainGuard == nil,
           localDefinitions.captures[id] == nil, try functionStateParameters(id, stateNames: stateNames).isEmpty {
            return try resolvedFunctionName(id)
        }
        var renderer = self
        renderer.renderingFunction = id
        let parameters = try function.parameters.prefix(own).map { try renderer.binderName($0.binder) }
        let body = try renderer.state(function.body, stateNames: stateNames)
        let value = try function.domainGuard.map { "CASE \(try renderer.state($0, stateNames: stateNames)) -> (\(body))" } ?? body
        return "LAMBDA \(parameters.joined(separator: ", ")) : \(value)"
    }

    /// The state variables that a call passes to the function after its own arguments.
    private func functionStateParameters(
        _ id: ResolvedFunctionID, stateNames: [VariableID: String] = [:]
    ) throws -> [VariableID] {
        let captures = try functionStateCaptures(id)
        guard functionsReadingStateByName.contains(id) else { return captures }
        // The definition reads the real variables, so a substituted name cannot reach it.
        guard captures.allSatisfy({ stateNames[$0] == nil }) else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "functions[\(id.ordinal)]", expected: "a call against the current state",
                actual: "a call against substituted state names to a function that reads state by name",
                nextSafeAction: "Report this compiler defect; no generated output is safe to use.")
        }
        return []
    }

    private func functionStateCaptures(_ id: ResolvedFunctionID) throws -> [VariableID] {
        var pending = [id]
        var visited: Set<ResolvedFunctionID> = []
        var variables: Set<VariableID> = []
        while let current = pending.popLast() {
            guard visited.insert(current).inserted else { continue }
            guard functions.indices.contains(current.ordinal) else { throw missing("resolved function", current.ordinal) }
            let function = functions[current.ordinal]
            var expressions = [function.body] + (function.domainGuard.map { [$0] } ?? [])
            while let expression = expressions.popLast() {
                switch expression.operation {
                case .stateVariable(let variable): variables.insert(variable)
                case .call(let callee):
                    if let plan = operatorParameters {
                        // A call through an operator parameter reads what its LAMBDA reads, where the LAMBDA is written.
                        if plan.parameterCalls[current]?[callee] != nil { break }
                        for (parameter, callback) in plan.arguments[callee] ?? [:]
                        where plan.forwarded[current]?[callee]?[parameter] == nil {
                            pending.append(callback)
                        }
                    }
                    pending.append(callee)
                default: break
                }
                expressions.append(contentsOf: expression.children)
            }
        }
        return variables.sorted { $0.ordinal < $1.ordinal }
    }

    private func stateCaptureName(_ variable: VariableID) throws -> String {
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(layout.declarations.map(\.name)).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName))
            .union(layout.actions.map(\.renderedName))
        var name = "__\(moduleName)_state\(variable.ordinal)"
        while occupied.contains(name) { name += "_" }
        return name
    }

    private func resolvedFunctionName(_ id: ResolvedFunctionID) throws -> String {
        guard functions.indices.contains(id.ordinal) else { throw missing("resolved function", id.ordinal) }
        if let name = functionNames[id] { return name }
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(layout.declarations.map(\.name)).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName))
            .union(layout.actions.map(\.renderedName))
        var name = "__\(moduleName)_resolvedFunction\(id.ordinal)"
        while occupied.contains(name) { name += "_" }
        return name
    }

    func action(_ expression: CompiledActionExpr) throws -> String {
        try actionSource(expression).description
    }

    func actionSource(_ expression: CompiledActionExpr) throws -> TLAExpressionSource {
        var tasks = [ActionRenderingTask.expression(expression)]
        var parts: [TLAExpressionSource] = []
        func schedule(_ values: [ActionRenderingTask]) {
            tasks.append(contentsOf: values.reversed())
        }
        while let task = tasks.popLast() {
            switch task {
            case .text(let value):
                parts.append(.text(value))
            case .assemble(let compound, let start):
                if let node = try compound.construct(parts[start...]) {
                    parts.replaceSubrange(start..., with: [.syntax(node)])
                }
            case .expression(let action):
                switch action {
                case .assign(let variable, let value):
                    let target = try variableName(variable)
                    if let outcome = try checkedCallOutcome(value) {
                        parts.append(.text("\(outcome.successPrefix)\(target)' = \(outcome.local).value\(outcome.successSuffix)"))
                    } else if let fold = try directFoldOutcome(value, consumer: "assign\(variable.ordinal)") {
                        parts.append(.text(fold.onSuccess("\(target)' = \(fold.value)")))
                    } else {
                        let reference = TLAExpressionSource.reference(target)
                        let next = reference.expression.map { TLAExpressionSource.syntax(.prime($0)) } ?? .text("\(target)'")
                        let assignment = try next.infix(.equal, stateSource(value))
                        parts.append(try actionGuard(assignment, by: evaluationDefined(value)))
                    }
                case .unchanged(let variable):
                    parts.append(try TLAExpressionSource.reference(variableName(variable)).prefixed(.unchanged, separator: " "))
                case .guard_(let condition):
                    let predicate = try guardSource(condition)
                    let defined = try evaluationDefined(condition)
                    // A state predicate produces one Boolean, not a successor per existential witness.
                    let rendered: TLAExpressionSource
                    if case .value(.boolean) = condition.operation {
                        rendered = predicate
                    } else {
                        rendered = predicate.parenthesized().infix(.equal, .literal(.bool(true)))
                    }
                    parts.append(actionGuard(rendered, by: defined))
                case .existsAction(let binder, let set, let body):
                    let defined = try evaluationDefined(set)
                    let name = try binderName(binder)
                    if let defined {
                        parts.append(.text("(IF \(defined) THEN "))
                    } else {
                        tasks.append(.assemble(.existential(name), start: parts.count))
                    }
                    parts.append(.text("(\\E \(name) \\in "))
                    parts.append(try stateSource(set))
                    parts.append(.text(": "))
                    schedule([.expression(body), .text(defined == nil ? ")" : ") ELSE FALSE)")])
                case .ifElse(let condition, let then, let otherwise):
                    let defined = try evaluationDefined(condition)
                    if let defined {
                        parts.append(.text("(IF \(defined) THEN "))
                    } else {
                        tasks.append(.assemble(.conditional, start: parts.count))
                    }
                    parts.append(.text("(IF "))
                    parts.append(try stateSource(condition))
                    parts.append(.text(" THEN ("))
                    schedule([
                        .expression(then), .text(") ELSE ("), .expression(otherwise),
                        .text(defined == nil ? "))" : ")) ELSE FALSE)")
                    ])
                case .define(let binder, let value, let body):
                    if let outcome = try checkedBinding(binder, value, body) {
                        // Bind the value of the call that supplied the failure site and operands.
                        parts.append(.text("\(outcome.successPrefix)LET \(try binderName(binder)) == \(outcome.local).value IN "))
                        schedule([.expression(body), .text(outcome.successSuffix)])
                        continue
                    }
                    if let fold = try directFoldOutcome(value, consumer: "define\(binder.ordinal)") {
                        let name = try binderName(binder)
                        let reached = fold.successScope()
                        parts.append(.text(reached.prefix + "(LET \(name) == \(fold.value) IN "))
                        schedule([.expression(body), .text(")" + reached.suffix)])
                        continue
                    }
                    let defined = try evaluationDefined(value)
                    let name = try binderName(binder)
                    if let defined {
                        parts.append(.text("(IF \(defined) THEN "))
                    } else {
                        tasks.append(.assemble(.definition(name), start: parts.count))
                    }
                    parts.append(.text("(LET \(name) == "))
                    parts.append(try stateSource(value))
                    parts.append(.text(" IN "))
                    schedule([.expression(body), .text(defined == nil ? ")" : ") ELSE FALSE)")])
                case .and(let lhs, let rhs):
                    tasks.append(.assemble(.junction(.and), start: parts.count))
                    parts.append(.text("("))
                    schedule([.expression(lhs), .text(" /\\ "), .expression(rhs), .text(")")])
                case .or(let lhs, let rhs):
                    tasks.append(.assemble(.junction(.or), start: parts.count))
                    parts.append(.text("("))
                    schedule([.expression(lhs), .text(" \\/ "), .expression(rhs), .text(")")])
                }
            }
        }
        if parts.count == 1 { return parts[0] }
        // The compound action worklist leaves opaque checked scopes as fragments so that
        // deep actions serialize once even when some children must stay in the legacy layout.
        return .text(parts.map(\.description).joined())
    }

    private func actionGuard(_ body: TLAExpressionSource, by defined: String?) -> TLAExpressionSource {
        guard let defined else { return body }
        return TLAExpressionSource.text(defined).ifThen(body, otherwise: .literal(.bool(false)))
    }

    func choiceFailure(_ action: CompiledActionExpr) throws -> String? {
        try failurePredicate(action, choicesOnly: true, sharing: nil)
    }

    func anyFailurePredicate(_ action: CompiledActionExpr, sharing scope: CandidateFailureScope? = nil) throws -> String? {
        try failurePredicate(action, choicesOnly: false, sharing: scope)
    }

    /// Keep pending action contexts off the call stack while an operand is rendered.
    /// Both queries follow the same reachability rules, but an earlier non-choice
    /// failure also suppresses a later choice failure in a disjunction.
    private func failurePredicate(
        _ root: CompiledActionExpr, choicesOnly: Bool, sharing scope: CandidateFailureScope?
    ) throws -> String? {
        typealias Selection = (predicate: String, defined: String?)
        enum Task {
            case visit(CompiledActionExpr)
            case bind(BinderID, CompiledExpression)
            case exists(BinderID, CompiledExpression, CompiledActionExpr, String?)
            case guardBody(Selection, String?)
            case branches(Selection, String?)
            case conjunction(CompiledActionExpr)
            case alternatives
            case choices(String?)
        }
        func expression(_ value: CompiledExpression) throws -> String? {
            try choicesOnly ? expressionChoiceFailure(value) : expressionAnyFailure(value)
        }
        func guarded(_ predicate: String, by defined: String?) -> String {
            defined.map { "(IF \($0) THEN \(predicate) ELSE FALSE)" } ?? predicate
        }
        var pending: [Task] = [.visit(root)]
        var results: [String?] = []
        while let task = pending.popLast() {
            switch task {
            case .visit(let node):
                switch node {
                case .assign(let variable, let value):
                    if !choicesOnly, let fold = try directFoldOutcome(value, consumer: "assign\(variable.ordinal)") {
                        results.append(fold.onSuccess("FALSE", otherwise: "TRUE"))
                    } else {
                        results.append(try expression(value))
                    }
                case .unchanged:
                    results.append(nil)
                case .guard_(let condition):
                    results.append(try expression(condition))
                case .existsAction(let binder, let domain, let body):
                    pending.append(.exists(binder, domain, body, try expression(domain)))
                    pending.append(.visit(body))
                case .define(let binder, let value, let body):
                    pending.append(.bind(binder, value))
                    pending.append(.visit(body))
                case .and(.guard_(let condition), let body):
                    let failure = try expression(condition)
                    guard let selection = try selectedCondition(condition) else {
                        results.append(failure)
                        continue
                    }
                    pending.append(.guardBody(selection, failure))
                    pending.append(.visit(body))
                case .and(let lhs, let rhs):
                    pending.append(.conjunction(lhs))
                    pending.append(.visit(rhs))
                    pending.append(.visit(lhs))
                case .or(let lhs, let rhs):
                    if choicesOnly {
                        pending.append(.choices(try anyFailurePredicate(lhs)))
                        pending.append(.visit(lhs))
                        pending.append(.visit(rhs))
                    } else {
                        pending.append(.alternatives)
                        pending.append(.visit(rhs))
                        pending.append(.visit(lhs))
                    }
                case .ifElse(let condition, let yes, let no):
                    let failure = try expression(condition)
                    guard let selection = try selectedCondition(condition) else {
                        results.append(failure)
                        continue
                    }
                    pending.append(.branches(selection, failure))
                    pending.append(.visit(no))
                    pending.append(.visit(yes))
                }
            case .bind(let binder, let value):
                let body = results.removeLast()
                if let fold = try directFoldOutcome(value, consumer: "define\(binder.ordinal)") {
                    let bound = try body.map { "(LET \(try binderName(binder)) == \(fold.value) IN \($0))" }
                    if choicesOnly {
                        results.append(bound.map { fold.onSuccess($0) })
                    } else {
                        results.append(fold.onSuccess(bound ?? "FALSE", otherwise: "TRUE"))
                    }
                    continue
                }
                let failure = try expression(value)
                guard let body else {
                    results.append(failure)
                    continue
                }
                let defined = try evaluationDefined(value)
                guard repeatable(value) || defined != nil else {
                    results.append(failure)
                    continue
                }
                let bound = "(LET \(try binderName(binder)) == \(try state(value)) IN \(body))"
                results.append(disjunction(failure, guarded(bound, by: defined)))
            case .exists(let binder, let domain, let body, let failure):
                guard let child = results.removeLast() else {
                    results.append(failure)
                    continue
                }
                let selected: String
                if choicesOnly {
                    selected = try firstFailingCandidate(binder, domain: domain, anyFailure: anyFailurePredicate(body),
                        selected: child, otherwise: "FALSE")
                } else {
                    let predicate = try scope?.reference(child, choice: binder) ?? child
                    selected = "(\\E \(try binderName(binder)) \\in \(try state(domain)): \(predicate))"
                }
                results.append(try disjunction(failure, guarded(selected, by: evaluationDefined(domain))))
            case .guardBody(let selection, let failure):
                guard let body = results.removeLast() else {
                    results.append(failure)
                    continue
                }
                let selected = choicesOnly
                    ? "((\(selection.predicate)) = TRUE /\\ \(body))"
                    : "(IF \(selection.predicate) THEN \(body) ELSE FALSE)"
                results.append(disjunction(failure, guarded(selected, by: selection.defined)))
            case .branches(let selection, let failure):
                let no = results.removeLast()
                let yes = results.removeLast()
                guard yes != nil || no != nil else {
                    results.append(failure)
                    continue
                }
                let branch = "(IF \(selection.predicate) THEN \(yes ?? "FALSE") ELSE \(no ?? "FALSE"))"
                results.append(disjunction(failure, guarded(branch, by: selection.defined)))
            case .conjunction(let lhs):
                guard let right = results.removeLast() else { continue }
                let left = results.removeLast()
                results.append(try disjunction(left, "((ENABLED (\(self.action(lhs)))) /\\ \(right))"))
            case .alternatives:
                guard let right = results.removeLast() else { continue }
                let left = results.removeLast()
                results.append(left.map { "(IF \($0) THEN TRUE ELSE \(right))" } ?? right)
            case .choices(let earlier):
                let left = results.removeLast()
                let right = results.removeLast()
                if let right {
                    results.append(disjunction(left, earlier.map { "(IF \($0) THEN FALSE ELSE \(right))" } ?? right))
                } else {
                    results.append(left)
                }
            }
        }
        return results.removeLast()
    }

    /// The terminal frame can copy this binding but cannot introduce another checked call.
    private func checkedBinding(
        _ binder: BinderID, _ value: CompiledExpression, _ body: CompiledActionExpr
    ) throws -> CheckedCallOutcome? {
        guard body.hasOnlyTotalFrameOperations(reading: binder) else { return nil }
        return try checkedCallOutcome(value)
    }

    /// One checked assignment and a total frame have exactly one reaching expression outcome.
    func choiceIsOrderedByCheckedCall(_ action: CompiledActionExpr) throws -> Bool {
        switch action {
        case .assign(_, let value):
            return try checkedCallOutcome(value) != nil
        case .define(let binder, let value, let body):
            return try checkedBinding(binder, value, body) != nil
        case .and(let lhs, let rhs):
            if lhs.hasOnlyTotalFrameOperations() { return try choiceIsOrderedByCheckedCall(rhs) }
            if rhs.hasOnlyTotalFrameOperations() { return try choiceIsOrderedByCheckedCall(lhs) }
            return false
        default:
            return false
        }
    }

    private func expressionChoiceFailure(_ value: CompiledExpression) throws -> String? {
        if let sites = try orderedFallibleSites(value) {
            // On the first failed guard the choice verdict is known; later guards stay unevaluated.
            var result: String?
            for site in sites.reversed() {
                if case .choice(let guard_) = site {
                    result = result.map { "(IF \(guard_) THEN \($0) ELSE TRUE)" } ?? "~(\(guard_))"
                } else if let later = result {
                    result = "(IF \(site.guard_) THEN \(later) ELSE FALSE)"
                }
            }
            return result
        }
        guard let defined = try choiceDefined(value) else { return nil }
        return "~(\(defined))"
    }

    func fullAlternativeFailureHistory(_ action: CompiledActionExpr, ordinal: Int) -> String? {
        let regions = action.orderedAlternativeFailureRegions(afterControlGuardOf: layout.programCounterID())
        guard let first = regions.first else { return nil }
        let entry: String?
        if let guardExpression = first.entryGuard {
            guard let rendered = try? state(guardExpression) else { return nil }
            entry = rendered
        } else {
            entry = nil
        }
        let source = "<<\(layout.variables.map(\.formalName).joined(separator: ", "))>>"

        func event(_ failure: RenderedEvaluationFailure, in region: AlternativeFailureRegion,
                   site: Int, branch: String, reached: String) -> String? {
            guard let binding = failure.observedBinding, let before = failure.rhsBindingsBefore,
                  before.count == site else { return nil }
            let prefix = zip(region.bindings.prefix(site), before).compactMap { origin, lexical -> String? in
                guard (try? binderName(origin.binder)) == lexical.name else { return nil }
                return "[binding |-> \(origin.binder.ordinal), target |-> \(origin.target.ordinal), value |-> \(lexical.name)]"
            }
            guard prefix.count == before.count else { return nil }
            let payload: String
            switch failure.kind {
            case .divisionByZero:
                payload = "<<\"divisionByZero\">>"
            case .negativeModuloDivisor:
                guard let divisor = failure.operands else { return nil }
                payload = "<<\"negativeModuloDivisor\", \(divisor)>>"
            case .overflow(let operation):
                guard let operands = failure.operands else { return nil }
                payload = "<<\"integerOverflow\", \"\(operation.rawValue)\", \(operands)>>"
            default:
                return nil
            }
            let occurrence = "[source |-> \(source), action |-> \(ordinal), branch |-> \(branch), "
                + "site |-> \(binding.ordinal), target |-> \(region.bindings[site].target.ordinal), payload |-> \(payload), "
                + "before |-> \(renderRHSBindingPrefix(before, projecting: prefix))]"
            return "(IF \(reached) THEN <<\(occurrence)>> ELSE <<>>)"
        }

        var events: [String] = []
        if first.observesWholeAction {
            guard let failures = try? evaluationFailures(action, retainingAllRHSBindings: true) else { return nil }
            for failure in failures {
                guard let binding = failure.observedBinding, let region = regions.first(where: {
                    $0.sharedIndex(of: binding) != nil || $0.index(of: binding) != nil
                }) else { return nil }
                let shared = region.sharedIndex(of: binding)
                guard let site = shared ?? region.index(of: binding),
                      let observed = event(failure, in: region, site: site,
                        branch: shared == nil ? String(region.armOrdinal) : "<<>>", reached: failure.predicate)
                else { return nil }
                events.append(observed)
            }
        } else if first.selector != nil, first.sharedBindingCount > 0 {
            // Walk the complete action so prior LETs enclose the selector and a failing
            // shared definition suppresses all later definitions and both alternatives.
            guard let failures = try? evaluationFailures(action, retainingAllRHSBindings: true) else { return nil }
            for failure in failures {
                guard let binding = failure.observedBinding else { return nil }
                if let site = first.sharedIndex(of: binding) {
                    guard let entry = event(failure, in: first, site: site, branch: "<<>>",
                                            reached: failure.predicate) else { return nil }
                    events.append(entry)
                } else {
                    guard let region = regions.first(where: { $0.index(of: binding) != nil }),
                          let site = region.index(of: binding),
                          let entry = event(failure, in: region, site: site, branch: String(region.armOrdinal),
                                            reached: failure.predicate) else { return nil }
                    events.append(entry)
                }
            }
        } else {
            // The selector has no shared lexical bindings on this route.
            let selection: (predicate: String, defined: String?)?
            if let selector = regions.first?.selector {
                guard let value = try? selectedCondition(selector) else { return nil }
                selection = value
            } else {
                selection = nil
            }

            for region in regions {
                guard let failures = try? evaluationFailures(region.body, retainingAllRHSBindings: true),
                      selection != nil || !failures.isEmpty else { return nil }
                for failure in failures {
                    guard let binding = failure.observedBinding, let site = region.index(of: binding) else { return nil }
                    let reached: String
                    if let selection {
                        let selected = region.armOrdinal == 0
                            ? "(IF \(selection.predicate) THEN \(failure.predicate) ELSE FALSE)"
                            : "(IF \(selection.predicate) THEN FALSE ELSE \(failure.predicate))"
                        reached = selection.defined.map { "(IF \($0) THEN \(selected) ELSE FALSE)" } ?? selected
                    } else {
                        reached = failure.predicate
                    }
                    let guarded = entry.map { "(IF \($0) THEN \(reached) ELSE FALSE)" } ?? reached
                    guard let observed = event(failure, in: region, site: site, branch: String(region.armOrdinal),
                                               reached: guarded) else { return nil }
                    events.append(observed)
                }
            }
        }
        return events.isEmpty ? nil : events.joined(separator: " \\o ")
    }

    func evaluationFailures(_ action: CompiledActionExpr, retainingRHSBindings: Bool = false,
                            retainingAllRHSBindings: Bool = false, sharing scope: CandidateFailureScope? = nil) throws -> [RenderedEvaluationFailure] {
        typealias Failures = [RenderedEvaluationFailure]
        typealias Selection = (predicate: String, defined: String?)
        struct Context {
            var retainRHS = false
            var retainAll = false
            var scope: CandidateFailureScope?
        }
        enum Task {
            case visit(CompiledActionExpr, Context)
            case exists(BinderID, CompiledExpression, CompiledActionExpr, Failures, CandidateFailureScope?)
            case bind(FailureDefinition, Context)
            case branches(Selection, Failures, Bool)
            case guardBody(Selection, Failures, Bool)
            case conjunction(CompiledActionExpr)
            case nextAlternative(CompiledActionExpr, CompiledActionExpr, Context)
            case alternatives(String?)
            case concatenate
        }

        func quantified(_ binder: BinderID, _ domain: CompiledExpression, _ body: CompiledActionExpr,
                        _ domainFailures: Failures, _ bodyFailures: Failures, scope: CandidateFailureScope?) throws -> Failures {
            guard !bodyFailures.isEmpty else { return domainFailures }
            let defined = try evaluationDefined(domain)
            let uses = bodyFailures.reduce(0) { $0 + ($1.operands == nil ? 1 : 2) }
            let allFailures = try anyFailurePredicate(body, sharing: scope).map {
                try scope?.reference($0, choice: binder, uses: uses) ?? $0
            }
            return try domainFailures + bodyFailures.enumerated().map { index, failure in
                let site = try scope?.reference(failure.predicate, choice: binder, site: index, uses: failure.operands == nil ? 1 : 2) ?? failure.predicate
                let predicate = try firstFailingCandidate(binder, domain: domain, anyFailure: allFailures,
                    selected: site, otherwise: "FALSE")
                let operands = try failure.operands.map { value in
                    try firstFailingCandidate(binder, domain: domain, anyFailure: allFailures,
                        selected: "(IF \(site) THEN {\(value)} ELSE {})", otherwise: "{}")
                }
                return .init(
                    predicate: defined.map { "(IF \($0) THEN \(predicate) ELSE FALSE)" } ?? predicate,
                    operands: operands,
                    kind: failure.kind)
            }
        }

        func definition(_ binder: BinderID, _ value: CompiledExpression) throws -> FailureDefinition {
            if let fold = try directFoldOutcome(value, consumer: "define\(binder.ordinal)") {
                return .init(binder: binder, value: value, defined: nil, fold: fold, failures: foldEvaluationFailures(fold))
            }
            return try .init(binder: binder, value: value, defined: evaluationDefined(value), fold: nil,
                             failures: expressionEvaluationFailures(value))
        }

        func binding(_ definition: FailureDefinition, before failures: Failures, in context: Context) throws -> Failures {
            let retainingAllRHSBindings = context.retainAll
            let retainingRHSBindings = context.retainRHS
            let binder = definition.binder
            var valueFailures = definition.failures.map { failure in
                if !retainingAllRHSBindings {
                    guard retainingRHSBindings, case .overflow(.addition) = failure.kind else { return failure }
                }
                // Failure in this RHS cannot observe its own capture, even at a later addition node.
                return .init(predicate: failure.predicate, operands: failure.operands, kind: failure.kind,
                    rhsBindingsBefore: [], observedBinding: retainingAllRHSBindings ? binder : nil)
            }
            // shortcut: values without a complete definedness rule still stop later-failure enumeration.
            let fold = definition.fold
            let defined = definition.defined
            guard fold != nil || repeatable(definition.value) || defined != nil else {
                return valueFailures
            }
            let name = try binderName(binder)
            let renderedValue = try fold?.value ?? state(definition.value)
            let prefixValue = fold?.bind(renderedValue) ?? renderedValue
            func bind(_ body: String) -> String { "(LET \(name) == \(renderedValue) IN \(body))" }
            for failure in failures {
                let bound = bind(failure.predicate)
                let predicate = fold?.onSuccess(bound) ?? defined.map { "(IF \($0) THEN \(bound) ELSE FALSE)" } ?? bound
                let operands = failure.operands.map { fold?.onSuccess(bind($0), otherwise: "<<>>") ?? bind($0) }
                valueFailures.append(.init(predicate: predicate, operands: operands, kind: failure.kind,
                    rhsBindingsBefore: failure.rhsBindingsBefore.map { [(name, prefixValue)] + $0 },
                    observedBinding: failure.observedBinding))
            }
            return valueFailures
        }

        func selected(_ failures: Failures, by selection: Selection, whenTrue: Bool, retainingAll: Bool) -> Failures {
            failures.map {
                let predicate = whenTrue
                    ? "(IF \(selection.predicate) THEN \($0.predicate) ELSE FALSE)"
                    : "(IF \(selection.predicate) THEN FALSE ELSE \($0.predicate))"
                return .init(predicate: selection.defined.map { "(IF \($0) THEN \(predicate) ELSE FALSE)" } ?? predicate,
                    operands: $0.operands, kind: $0.kind,
                    rhsBindingsBefore: retainingAll ? $0.rhsBindingsBefore : nil,
                    observedBinding: retainingAll ? $0.observedBinding : nil)
            }
        }

        // Capture the reporting context when crossing each branch. The continuation
        // consumes the child results in authored order, including empty failure lists.
        let entry = Context(retainRHS: retainingRHSBindings, retainAll: retainingAllRHSBindings, scope: scope)
        var pending: [Task] = [.visit(action, entry)]
        var results: [Failures] = []
        while let task = pending.popLast() {
            switch task {
            case .visit(let node, let context):
                switch node {
                case .assign(let variable, let value):
                    if let fold = try directFoldOutcome(value, consumer: "assign\(variable.ordinal)") {
                        results.append(foldEvaluationFailures(fold))
                    } else {
                        results.append(try expressionEvaluationFailures(value))
                    }
                case .unchanged:
                    results.append([])
                case .guard_(let condition):
                    results.append(try expressionEvaluationFailures(condition))
                case .existsAction(let binder, let domain, let body):
                    pending.append(.exists(binder, domain, body, try expressionEvaluationFailures(domain), context.scope))
                    pending.append(.visit(body, Context(scope: context.scope)))
                case .define(let binder, let value, let body):
                    let row = try definition(binder, value)
                    var suffix = context
                    // Validate the entire suffix, but do not outline unreachable callers.
                    if row.fold == nil && row.defined == nil && !repeatable(value) { suffix.scope = nil }
                    pending.append(.bind(row, context))
                    pending.append(.visit(body, suffix))
                case .ifElse(let condition, let yes, let no):
                    let failures = try expressionEvaluationFailures(condition)
                    guard let selection = try selectedCondition(condition) else {
                        results.append(failures)
                        continue
                    }
                    let child = Context(retainAll: context.retainAll, scope: context.scope)
                    pending.append(.branches(selection, failures, context.retainAll))
                    pending.append(.visit(no, child))
                    pending.append(.visit(yes, child))
                case .and(.guard_(let condition), let body):
                    let failures = try expressionEvaluationFailures(condition)
                    guard let selection = try selectedCondition(condition) else {
                        results.append(failures)
                        continue
                    }
                    pending.append(.guardBody(selection, failures, context.retainAll))
                    pending.append(.visit(body, context))
                case .and(let lhs, let rhs):
                    let child = Context(retainRHS: context.retainRHS, scope: context.scope)
                    pending.append(.conjunction(lhs))
                    pending.append(.visit(rhs, child))
                    pending.append(.visit(lhs, child))
                case .or(let lhs, let rhs):
                    let child = Context(retainAll: context.retainAll, scope: context.scope)
                    if context.retainAll {
                        pending.append(.concatenate)
                        pending.append(.visit(rhs, child))
                    } else {
                        pending.append(.nextAlternative(lhs, rhs, child))
                    }
                    pending.append(.visit(lhs, child))
                }
            case .exists(let binder, let domain, let body, let failures, let scope):
                let child = results.removeLast()
                results.append(try quantified(binder, domain, body, failures, child, scope: scope))
            case .bind(let row, let context):
                let body = results.removeLast()
                results.append(try binding(row, before: body, in: context))
            case .branches(let selection, let failures, let retainAll):
                let no = results.removeLast()
                let yes = results.removeLast()
                results.append(failures + selected(yes, by: selection, whenTrue: true, retainingAll: retainAll)
                    + selected(no, by: selection, whenTrue: false, retainingAll: retainAll))
            case .guardBody(let selection, let failures, let retainAll):
                let body = results.removeLast()
                results.append(failures + body.map {
                    let predicate = retainAll
                        ? "(IF \(selection.predicate) THEN \($0.predicate) ELSE FALSE)"
                        : "((\(selection.predicate)) = TRUE /\\ \($0.predicate))"
                    return .init(predicate: selection.defined.map { "(IF \($0) THEN \(predicate) ELSE FALSE)" } ?? predicate,
                        operands: $0.operands, kind: $0.kind, rhsBindingsBefore: $0.rhsBindingsBefore,
                        observedBinding: $0.observedBinding)
                })
            case .conjunction(let lhs):
                let right = results.removeLast()
                guard !right.isEmpty else { continue }
                let left = results.removeLast()
                let reachedRight = "(ENABLED (\(try self.action(lhs))))"
                results.append(left + right.map {
                    .init(predicate: "(\(reachedRight) /\\ \($0.predicate))", operands: $0.operands, kind: $0.kind,
                        rhsBindingsBefore: $0.rhsBindingsBefore)
                })
            case .nextAlternative(let lhs, let rhs, let child):
                pending.append(.alternatives(try anyFailurePredicate(lhs, sharing: child.scope)))
                pending.append(.visit(rhs, child))
            case .alternatives(let earlier):
                let right = results.removeLast()
                let left = results.removeLast()
                results.append(left + right.map { failure in
                    .init(predicate: earlier.map { "(IF \($0) THEN FALSE ELSE \(failure.predicate))" }
                        ?? failure.predicate, operands: failure.operands, kind: failure.kind)
                })
            case .concatenate:
                let right = results.removeLast()
                let left = results.removeLast()
                results.append(left + right)
            }
        }
        return results.removeLast()
    }

    private func expressionAnyFailure(_ value: CompiledExpression) throws -> String? {
        if let defined = try evaluationDefined(value), defined != "TRUE" { return "~(\(defined))" }
        let predicates = try expressionEvaluationFailures(value).map(\.predicate)
            + (try expressionChoiceFailure(value).map { [$0] } ?? [])
        guard !predicates.isEmpty else { return nil }
        return predicates.count == 1 ? predicates[0] : "(\(predicates.joined(separator: " \\/ ")))"
    }

    private func disjunction(_ first: String?, _ second: String) -> String {
        first.map { "(\($0) \\/ \(second))" } ?? second
    }

    private var stringOrderName: String {
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(layout.declarations.map(\.name)).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName)).union(layout.actions.map(\.renderedName))
            .union(moduleNames.values)
        var name = "__SwiftTLAStringLE"
        while occupied.contains(where: { $0.hasPrefix(name) }) { name += "_" }
        return name
    }

    /// The names in the module's FoldRight definition, each one that the module does not declare.
    private var foldRightNames: [String: String] {
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(layout.declarations.map(\.name)).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName)).union(layout.actions.map(\.renderedName))
            .union(moduleNames.values)
        var names: [String: String] = [:]
        for name in ["FoldRight", "op", "seq", "base", "iter", "s", "x", "m", "n"] {
            var candidate = name
            while occupied.contains(candidate) { candidate += "_" }
            names[name] = candidate
        }
        return names
    }

    /// Makes the module define FoldRight for an expression that is rendered into it afterwards.
    func declareFoldRight() { finiteCandidateCache.usesFoldRight = true }

    /// CommunityModules' `FoldRight` (SequencesExt.tla), with its `MapThenFoldSet` and `Min` calls written out.
    /// The module carries the text itself: TLC replaces operators of a module named SequencesExt or Folds by
    /// Java code when the CommunityModules jar is on its class path (see `communityModuleNamesWithOverrides`).
    /// The definition is local, so a module that extends or instantiates this one does not see the name.
    func foldRightDefinition() -> String? {
        guard finiteCandidateCache.usesFoldRight else { return nil }
        let names = foldRightNames
        let fold = names["FoldRight"]!, op = names["op"]!, seq = names["seq"]!, base = names["base"]!
        let iter = names["iter"]!, s = names["s"]!, x = names["x"]!, m = names["m"]!, n = names["n"]!
        return """
        LOCAL \(fold)(\(op)(_, _), \(seq), \(base)) ==
            LET RECURSIVE \(iter)(_)
                \(iter)(\(s)) == IF \(s) = {} THEN \(base)
                           ELSE LET \(x) == CHOOSE \(m) \\in \(s) : \\A \(n) \\in \(s) : \(m) <= \(n)
                                IN \(op)(\(seq)[\(x)], \(iter)(\(s) \\ {\(x)}))
            IN \(iter)(DOMAIN \(seq))
        """
    }

    func stringOrderDefinitions() -> [String] {
        guard finiteCandidateCache.usesStringOrder else { return [] }
        let compare = stringOrderName
        let math = compare + "Nat"
        let a = compare + "A", b = compare + "B"
        let ascii = compare + "ASCII", hex = compare + "Hex"
        let rank = compare + "Rank", byte = compare + "Byte", key = compare + "Key"
        let text = compare + "Text", char = compare + "Char", alphabet = compare + "Alphabet"
        let start = compare + "Start", index = compare + "Index"
        let left = compare + "Left", right = compare + "Right", limit = compare + "Limit"
        let diff = compare + "Diff", first = compare + "First", other = compare + "Other"
        let printable = String(decoding: (32...126).map(UInt8.init), as: UTF8.self)
        let prefix = FormalStringEncoding.prefix
        let width = prefix.utf8.count
        // The pinned Sequences overrides give character indices for the ASCII encoding.
        return [TLAModuleSource.localInstance(math, of: "Naturals"), """
        LOCAL \(compare)(\(a), \(b)) ==
            LET \(ascii) == \(TLAValue.string(printable))
                \(hex) == "0123456789ABCDEF"
                \(rank)(\(char), \(alphabet)) ==
                    CHOOSE \(index) \\in \(math)!..(1, Len(\(alphabet))) :
                        SubSeq(\(alphabet), \(index), \(index)) = \(char)
                \(byte)(\(char)) ==
                    CASE \(char) = \(TLAValue.string("\t")) -> 9
                      [] \(char) = \(TLAValue.string("\n")) -> 10
                      [] \(char) = \(TLAValue.string("\u{c}")) -> 12
                      [] \(char) = \(TLAValue.string("\r")) -> 13
                      [] OTHER -> \(math)!+(31, \(rank)(\(char), \(ascii)))
                \(key)(\(text)) ==
                    IF IF \(math)!<=(\(width), Len(\(text))) THEN SubSeq(\(text), 1, \(width)) = "\(prefix)" ELSE FALSE
                    THEN [\(index) \\in \(math)!..(1, \(math)!\\div(\(math)!-(Len(\(text)), \(width)), 2)) |->
                          LET \(start) == \(math)!+(\(width - 1), \(math)!*(2, \(index)))
                          IN \(math)!-(\(math)!+(\(math)!*(16, \(rank)(SubSeq(\(text), \(start), \(start)), \(hex))),
                               \(rank)(SubSeq(\(text), \(math)!+(\(start), 1), \(math)!+(\(start), 1)), \(hex))), 17)]
                    ELSE [\(index) \\in \(math)!..(1, Len(\(text))) |-> \(byte)(SubSeq(\(text), \(index), \(index)))]
                \(left) == \(key)(\(a))
                \(right) == \(key)(\(b))
                \(limit) == IF \(math)!<=(Len(\(left)), Len(\(right))) THEN Len(\(left)) ELSE Len(\(right))
                \(diff) == {\(index) \\in \(math)!..(1, \(limit)) : \(left)[\(index)] # \(right)[\(index)]}
            IN IF \(diff) = {}
               THEN \(math)!<=(Len(\(left)), Len(\(right)))
               ELSE LET \(first) == CHOOSE \(index) \\in \(diff) :
                            \\A \(other) \\in \(diff) : \(math)!<=(\(index), \(other))
                    IN \(math)!<(\(left)[\(first)], \(right)[\(first)])
        """]
    }

    private func canonicalLeastPredicate(_ type: CompiledValueType, _ member: String, _ other: String,
                                         dynamicStrings: Bool = false) throws -> String? {
        switch type {
        case .int: return "\(member) <= \(other)"
        case .bool: return "(\(member) = FALSE \\/ \(other) = TRUE)"
        case .string where dynamicStrings:
            finiteCandidateCache.usesStringOrder = true
            return "\(stringOrderName)(\(member), \(other))"
        case .tuple(let fields):
            return try lexicographicLeast(fields.enumerated().map { ("[\($0.offset + 1)]", $0.element) }, member, other, dynamicStrings: dynamicStrings)
        case .record(let fields), .nominalRecord(_, let fields):
            let keys = fields.sorted { FormalStringIdentity.less($0.name, $1.name) }
            return try lexicographicLeast(keys.map { ("[\(TLAValue.string($0.name))]", $0.type) }, member, other, dynamicStrings: dynamicStrings)
        case .oneOf(let a, let b):
            // Distinct first keys order unlike records before any field value can break the tie.
            guard let aKey = a.recordFields?.map(\.name).min(by: FormalStringIdentity.less),
                  let bKey = b.recordFields?.map(\.name).min(by: FormalStringIdentity.less),
                  !FormalStringIdentity.equal(aKey, bKey) else { return nil }
            let (early, late, key) = FormalStringIdentity.less(aKey, bKey) ? (a, b, aKey) : (b, a, bKey)
            guard let earlyOrder = try canonicalLeastPredicate(early, member, other, dynamicStrings: dynamicStrings),
                  let lateOrder = try canonicalLeastPredicate(late, member, other, dynamicStrings: dynamicStrings) else { return nil }
            let leftIsEarly = "\(TLAValue.string(key)) \\in DOMAIN \(member)"
            let rightIsEarly = "\(TLAValue.string(key)) \\in DOMAIN \(other)"
            return "(IF \(leftIsEarly) THEN (IF \(rightIsEarly) THEN \(earlyOrder) ELSE TRUE) "
                + "ELSE (IF \(rightIsEarly) THEN FALSE ELSE \(lateOrder)))"
        default:
            guard let members = choiceMembers(type), !members.isEmpty,
                  members.allSatisfy(choiceMemberHasExactIdentity) else { return nil }
            return try rankedLeastPredicate(members.sorted(), member, other)
        }
    }

    private func sequenceLeast(_ member: String, _ other: String, integerElements: Bool,
                               index: String, prefix: String) -> String {
        let equalPrefix = "(\\A \(prefix) \\in 1..(\(index) - 1) : \(member)[\(prefix)] = \(other)[\(prefix)])"
        let less = integerElements
            ? "\(member)[\(index)] < \(other)[\(index)]"
            : "(\(member)[\(index)] = FALSE /\\ \(other)[\(index)] = TRUE)"
        let firstDifference = "(\\E \(index) \\in 1..Len(\(member)) : IF \(index) <= Len(\(other)) THEN (\(equalPrefix) /\\ \(less)) ELSE FALSE)"
        let properPrefix = "(IF Len(\(member)) < Len(\(other)) THEN (\\A \(prefix) \\in 1..Len(\(member)) : \(member)[\(prefix)] = \(other)[\(prefix)]) ELSE FALSE)"
        return "(\(member) = \(other) \\/ \(firstDifference) \\/ \(properPrefix))"
    }

    private func lexicographicLeast(_ fields: [(String, CompiledValueType)], _ member: String, _ other: String,
                                    dynamicStrings: Bool) throws -> String? {
        var suffix = "TRUE"
        for (access, type) in fields.reversed() {
            let left = member + access
            let right = other + access
            guard let order = try canonicalLeastPredicate(type, left, right, dynamicStrings: dynamicStrings) else { return nil }
            suffix = suffix == "TRUE" ? order : "(IF \(left) = \(right) THEN \(suffix) ELSE \(order))"
        }
        return suffix
    }

    private func rankedLeastPredicate(_ members: [CompiledValue], _ member: String, _ other: String) throws -> String {
        func rank(_ value: String) throws -> String {
            let cases = try members.enumerated().map { index, member in
                "\(value) = \(try literal(member)) -> \(index)"
            }.joined(separator: " [] ")
            return "(CASE \(cases))"
        }
        return try "\(rank(member)) <= \(rank(other))"
    }

    private func firstFailingCandidate(
        _ binder: BinderID,
        domain: CompiledExpression,
        anyFailure: String?,
        selected: String,
        otherwise: String
    ) throws -> String {
        guard let failure = anyFailure else {
            throw CompilationDiagnostic(code: .unsupportedCanonicalCandidateOrder, stage: .rendering,
                path: "actions.with[\(binder.ordinal)].domain",
                expected: "an aggregate branch-failure predicate",
                actual: "the branch has no aggregate failure predicate",
                nextSafeAction: "Report the missing compiled failure predicate for this With branch.")
        }
        var occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(layout.declarations.map(\.name)).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName))
            .union(layout.actions.map(\.renderedName))
        func fresh(_ stem: String) -> String {
            var name = "__SwiftTLA\(stem)\(binder.ordinal)"
            while !occupied.insert(name).inserted { name += "_" }
            return name
        }
        let bound = try binderName(binder)
        let failed = fresh("FailedCandidates")
        let first = fresh("FirstFailingCandidate")
        let earlier = fresh("EarlierCandidate")
        let ordered: String
        if case .set(let memberType) = domain.resultType,
           let typedOrder = try canonicalLeastPredicate(memberType, first, earlier) {
            ordered = typedOrder
        } else if let members = closedChoiceMembers(domain) ?? parameterChoiceMembers(domain) {
            ordered = try rankedLeastPredicate(members, first, earlier)
        } else if case .set(let memberType) = domain.resultType,
                  let dynamicOrder = try canonicalLeastPredicate(memberType, first, earlier, dynamicStrings: true) {
            ordered = dynamicOrder
        } else if case .set(let type) = domain.resultType, type == .array(.int) || type == .array(.bool) {
            ordered = sequenceLeast(first, earlier, integerElements: type == .array(.int),
                                    index: fresh("ChoiceIndex"), prefix: fresh("ChoicePrefix"))
        } else {
            throw CompilationDiagnostic(code: .unsupportedCanonicalCandidateOrder, stage: .rendering,
                path: "actions.with[\(binder.ordinal)].domain",
                expected: "a canonical order for every candidate in the domain",
                actual: "the state-dependent domain for \(bound) has type \(domain.resultType.swiftType) and no renderable total order",
                nextSafeAction: "Use an Int, Bool, finite enum, or finite parameter domain for a fallible With body.")
        }
        let least = "(CHOOSE \(first) \\in \(failed): \\A \(earlier) \\in \(failed): \(ordered))"
        return "(LET \(failed) == {\(bound) \\in \(try state(domain)): \(failure)} IN "
            + "(IF \(failed) = {} THEN \(otherwise) ELSE "
            + "(LET \(bound) == \(least) IN \(selected))))"
    }

    private func selectedCondition(_ condition: CompiledExpression) throws -> (predicate: String, defined: String?)? {
        let defined = try evaluationDefined(condition)
        guard arithmeticTreeIsRepeatable(condition) || defined != nil else { return nil }
        return (try state(condition), defined)
    }

    private func checkedShapePredicate(_ shape: FormalValueShape, value: String,
                                       sourceType: CompiledValueType, recordInput: CompiledValueType? = nil) throws -> String {
        func predicate(_ operand: String) throws -> String {
            try shape.predicate(for: operand, sourceType: sourceType, recordInput: recordInput,
                namedMembers: { enums.domains[$0]?.sorted() }, renderFinite: literal)
        }
        if let shapeOperators, case .record(let fields) = shape, fields.count > 1,
           fields.allSatisfy({ field in !field.name.isEmpty && field.name.utf8.allSatisfy {
               (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95
           } }) {
            let body = try predicate(shapeOperators.parameter)
            // A single record-set membership is already the compact TLA spelling.
            if body.hasPrefix("(DOMAIN "), body.contains("\(shapeOperators.parameter)[") {
                let words = fields.map { field in
                    field.name.prefix(1).uppercased() + field.name.dropFirst()
                }
                return shapeOperators.reference(named: "Has" + words.joined(separator: "And"), predicate: body, operand: value)
            }
        }
        return try predicate(value)
    }

    /// Share the shape test on a direct state read. A substituted operand can carry earlier writes or effects.
    private func sequenceCheck(_ shape: FormalValueShape, input: CompiledExpression,
                               stateNames: [VariableID: String]) throws -> String? {
        guard shape.checksSequenceElements(of: input.resultType), case .stateVariable(let id) = input.operation,
              stateNames[id] == nil, let shapeOperators else { return nil }
        let parameter = shapeOperators.parameter
        let body = try checkedShapePredicate(shape, value: parameter, sourceType: input.resultType)
        return try shapeOperators.reference(named: "IsCheckedSequence", predicate: body, operand: variableName(id))
    }

    func expressionEvaluationFailures(
        _ value: CompiledExpression, stateNames: [VariableID: String] = [:],
        sharePrefix: ((String) -> String)? = nil
    ) throws -> [RenderedEvaluationFailure] {
        let sites = try orderedFallibleSites(value, stateNames: stateNames)
            ?? arithmeticSites(value, stateNames: stateNames).map { .arithmetic(operation: $0.operation, guard_: $0.guard_, operands: $0.operands) }
        return renderEvaluationFailures(sites, sharePrefix: sharePrefix)
    }

    private func foldEvaluationFailures(_ fold: DirectFoldOutcome) -> [RenderedEvaluationFailure] {
        let combinations = fold.combinations.enumerated().map { index, site in
            site.observingFoldCell(fold.name, site: index + 1)
        }
        return renderEvaluationFailures(fold.inputs) + renderEvaluationFailures(combinations).map { failure in
            .init(predicate: fold.reached(failure.predicate),
                  operands: failure.operands.map { fold.reached($0, otherwise: "<<>>") }, kind: failure.kind)
        }
    }

    private func renderEvaluationFailures(_ sites: [OrderedEvaluationSite], sharePrefix: ((String) -> String)? = nil)
        -> [RenderedEvaluationFailure] {
        guard let lastFailure = sites.lastIndex(where: { site in
            if case .choice = site { return false }
            return true
        }) else { return [] }
        var failures: [RenderedEvaluationFailure] = []
        var preceding: [String] = []
        for (index, site) in sites[...lastFailure].enumerated() {
            func reached(_ guard_: String) -> String { preceded("~(\(guard_))", by: preceding) }
            switch site {
            case .choice: break
            case .noMatchingCase(let guard_):
                failures.append(.init(predicate: reached(guard_),
                    operands: nil, kind: .noMatchingCase))
            case .arithmetic(let operation, let guard_, let operands):
                failures.append(.init(predicate: reached(guard_),
                    operands: operands, kind: .overflow(operation)))
            case .divisionByZero(let guard_, let divisor):
                failures.append(.init(predicate: reached(guard_),
                    operands: divisor, kind: .divisionByZero))
            case .negativeModuloDivisor(let guard_, let divisor):
                failures.append(.init(predicate: reached(guard_),
                    operands: divisor, kind: .negativeModuloDivisor))
            case .functionArgumentOutsideDomain(let guard_):
                failures.append(.init(predicate: reached(guard_),
                    operands: nil, kind: .functionArgumentOutsideDomain))
            case .sequenceIndexOutOfBounds(let guard_, let operands):
                failures.append(.init(predicate: reached(guard_),
                    operands: operands, kind: .sequenceIndexOutOfBounds))
            case .emptySequence(let guard_):
                failures.append(.init(predicate: reached(guard_),
                    operands: nil, kind: .emptySequence))
            }
            if index < lastFailure {
                if lastFailure >= 2, let sharePrefix {
                    preceding = [sharePrefix(preceded(site.guard_, by: preceding))]
                } else {
                    preceding.append(site.guard_)
                }
            }
        }
        return failures
    }

    func evaluationDefined(
        _ value: CompiledExpression, stateNames: [VariableID: String] = [:]
    ) throws -> String? {
        if let sites = try orderedFallibleSites(value, stateNames: stateNames) {
            let defined: String = sites.reversed().reduce("TRUE") { result, site in
                "(IF \(site.guard_) THEN \(result) ELSE FALSE)"
            }
            return defined
        }
        return try choiceDefined(value, stateNames: stateNames)
            ?? arithmeticDefined(value, stateNames: stateNames)
    }

    private func preceded(_ predicate: String, by guards: [String]) -> String {
        guards.reversed().reduce(predicate) { result, guard_ in
            "(IF \(guard_) THEN \(result) ELSE FALSE)"
        }
    }

    private func checkedCallOutcome(
        _ expression: CompiledExpression, stateNames: [VariableID: String] = [:], forArgument: Bool = false
    ) throws -> CheckedCallOutcome? {
        let value = expression.computation
        guard configuredInt64 == nil, case .call(let id) = value.operation,
              !checkedCalls.unavailable.contains(id) else { return nil }
        // Value arguments of a Swift helper have already run when its body starts.
        // Generated captures and TLA+ value arguments retain their by-name binding.
        let eagerCount = functions[id.ordinal].eagerArgumentCount
        guard value.children.dropFirst(eagerCount).allSatisfy({ repeatable($0.computation) }) else { return nil }
        var argumentSites: [OrderedEvaluationSite] = []
        for child in value.children.prefix(eagerCount) where !repeatable(child.computation) {
            guard let evaluation = try orderedFallibleEvaluation(child, stateNames: stateNames, forArgument: true) else { return nil }
            argumentSites += evaluation.sites
        }
        let definition: CheckedCallDefinition
        if let existing = checkedCalls.definitions[id] {
            definition = existing
        } else {
            guard let candidate = try checkedCallDefinition(id) else {
                checkedCalls.unavailable.insert(id)
                return nil
            }
            definition = candidate
            checkedCalls.definitions[id] = definition
        }
        let hasFailures = !definition.sites.isEmpty || !argumentSites.isEmpty
        guard forArgument || hasFailures else { return nil }
        if hasFailures { checkedCalls.emitted.insert(id) }
        let arguments = try value.children.map { child in
            "[site |-> 0, operands |-> <<>>, value |-> \(try state(child, stateNames: stateNames))]"
        } + definition.stateCaptures.map { id in
            try stateNames[id] ?? variableName(id)
        }
        return CheckedCallOutcome(call: callSyntax(definition.name, arguments), local: definition.name + "Result",
            sites: definition.sites, argumentSites: argumentSites)
    }

    private func callSyntax(_ name: String, _ arguments: [String]) -> String {
        arguments.isEmpty ? name : "\(name)(\(arguments.joined(separator: ", ")))"
    }

    /// Build a value-or-failure projection of the same resolved functions the native emitter calls.
    /// A formal operator receives an expression for each argument. Passing a cell preserves those deferred
    /// reads: IF and strict primitive operations force cells only at their original evaluation points.
    private func checkedCallDefinition(_ entry: ResolvedFunctionID) throws -> CheckedCallDefinition? {
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(layout.declarations.map(\.name)).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName)).union(layout.actions.map(\.renderedName))
            .union(functionNames.values)
        var prefix = "__SwiftTLACheckedCall"
        while occupied.contains(where: { $0.hasPrefix(prefix) }) { prefix += "_" }
        let name = prefix + String(entry.ordinal)
        func function(_ id: ResolvedFunctionID) -> String { name + "Fn" + String(id.ordinal) }
        var pending = [entry]
        var reached: Set<ResolvedFunctionID> = []
        var signatures: [String] = []
        var bodies: [String] = []
        var sites: [CheckedCallSite] = []
        var stateCaptures: Set<VariableID> = []
        var number = 0
        func stateParameter(_ id: VariableID) -> String { name + "State" + String(id.ordinal) }
        func local() -> String {
            defer { number += 1 }
            return name + "Cell" + String(number)
        }
        func success(_ value: String) -> String {
            "[site |-> 0, operands |-> <<>>, value |-> \(value)]"
        }
        func failed(_ site: CheckedCallSite, operands: String = "<<>>") -> String {
            sites.append(site)
            return "[site |-> \(sites.count), operands |-> \(operands)]"
        }
        func bind(_ name: String, _ cell: String, then continuation: String) -> String {
            "(LET \(name) == \(cell) IN IF \(name).site = 0 THEN \(continuation) ELSE \(name))"
        }
        func body(_ value: CompiledExpression, bindings: [BinderID: String]) throws -> String? {
            switch value.operation {
            case .value:
                return success(try state(value))
            case .stateVariable(let id):
                stateCaptures.insert(id)
                return success(stateParameter(id))
            case .boundValue(let id):
                return bindings[id]
            case .convert:
                return try body(value.children[0], bindings: bindings)
            case .call(let id):
                var arguments: [String] = []
                for child in value.children {
                    guard let argument = try body(child, bindings: bindings) else { return nil }
                    arguments.append(argument)
                }
                pending.append(id)
                let count = functions[id.ordinal].eagerArgumentCount
                let names = arguments.prefix(count).map { _ in local() }
                let call = callSyntax(function(id), names + arguments.dropFirst(count))
                return zip(names, arguments).reversed().reduce(call) { next, pair in
                    bind(pair.0, pair.1, then: next)
                }
            case .letValue(let id, let eager):
                guard let valueCell = try body(value.children[0], bindings: bindings) else { return nil }
                let binder = local()
                var nested = bindings
                nested[id] = binder
                guard let result = try body(value.children[1], bindings: nested) else { return nil }
                if eager { return bind(binder, valueCell, then: result) }
                return "(LET \(binder) == \(valueCell) IN \(result))"
            case .ifThenElse, .and, .or:
                guard let condition = try body(value.children[0], bindings: bindings),
                      let next = try body(value.children[1], bindings: bindings) else { return nil }
                let conditionName = local()
                let result: String
                switch value.operation {
                case .ifThenElse:
                    guard let alternative = try body(value.children[2], bindings: bindings) else { return nil }
                    result = "(IF \(conditionName).value THEN \(next) ELSE \(alternative))"
                case .and:
                    result = "(IF \(conditionName).value THEN \(next) ELSE \(success("FALSE")))"
                default:
                    result = "(IF \(conditionName).value THEN \(success("TRUE")) ELSE \(next))"
                }
                return bind(conditionName, condition, then: result)
            case .choose(let binder):
                let domain = value.children[0]
                guard let cell = try body(domain, bindings: bindings) else { return nil }
                let domainName = local()
                let candidates = local()
                let other = local()
                let member = try binderName(binder)
                guard let least = try canonicalLeastPredicate(value.resultType, member, other),
                      let predicate = try totalSelectionPredicate(value.children[1], member: binder,
                        domain: domain, value: domainName + ".value") else { return nil }
                let failure = failed(.choice)
                let choice = success("(CHOOSE \(member) \\in \(candidates) : \\A \(other) \\in \(candidates) : \(least))")
                let selected = "(LET \(candidates) == {\(member) \\in \(domainName).value : \(predicate)} "
                    + "IN IF \(candidates) = {} THEN \(failure) ELSE \(choice))"
                return bind(domainName, cell, then: selected)
            case .add, .subtract, .multiply, .negate, .swiftQuotient, .swiftRemainder, .equal, .notEqual, .lessThan, .lessOrEqual,
                 .greaterThan, .greaterOrEqual, .not, .cardinality, .setDifference, .setLiteral, .tupleLiteral:
                var children: [String] = []
                for child in value.children {
                    guard let cell = try body(child, bindings: bindings) else { return nil }
                    children.append(cell)
                }
                let names = children.map { _ in local() }
                let field = try RecordFieldNameSyntax(validating: "value")
                let nodes = try names.map { name in
                    try MemberAccessExprSyntax(base: .reference(IdentifierSyntax(validating: name)), fieldName: field).expression
                }
                let operands = nodes.map(TLAExpressionSource.syntax)
                let isSwiftDivision = value.operation == .swiftQuotient || value.operation == .swiftRemainder
                let expression: String
                if isSwiftDivision {
                    let dividend = local(), divisor = local()
                    let computation = try swiftDivisionBody(value.operation, dividend: dividend, divisor: divisor,
                        magnitude: local(), remainder: local())
                    let withDivisor = try TLAExpressionSource.syntax(computation).binding(divisor, to: operands[1])
                    expression = try withDivisor.binding(dividend, to: operands[0]).description
                } else if let written = try value.operation.constructed(nodes, binderName: binderName) {
                    expression = written.description
                } else {
                    let syntax = try value.operation.tlaSyntax(operandCount: operands.count, binderName: binderName, recordName: local)
                    expression = syntax.map { part in
                        switch part {
                        case .text(let text): return text
                        case .operand(let index): return operands[index].description
                        }
                    }.joined()
                }
                var result = success(expression)
                if isSwiftDivision {
                    let sites = try signedDivisionSites(value.operation, dividend: operands[0], divisor: operands[1])
                    let failedSites = try sites.map { site in
                        switch site {
                        case .divisionByZero(_, let divisor): return failed(.divisionByZero, operands: divisor)
                        case .arithmetic(let operation, _, let operands): return failed(.arithmetic(operation), operands: operands)
                        default: throw CompiledValueType.diagnostic("rendering.swiftArithmetic", "expected a signed division site")
                        }
                    }
                    result = zip(sites, failedSites).reversed().reduce(result) { remainder, site in
                        "(IF \(site.0.guard_) THEN \(remainder) ELSE \(site.1))"
                    }
                } else if [.add, .subtract, .multiply, .negate].contains(value.operation) {
                    guard value.resultType == .int else { return nil }
                    let operation = try arithmeticSite(value.operation, operands: operands)
                    let failure = failed(.arithmetic(operation.operation), operands: operation.operands)
                    result = "(IF \(operation.guard_) THEN \(result) ELSE \(failure))"
                }
                let order = value.operation.evaluatesRightOperandFirst ? Array(children.indices.reversed()) : Array(children.indices)
                return order.reversed().reduce(result) { bind(names[$1], children[$1], then: $0) }
            default:
                return nil
            }
        }
        while let id = pending.popLast() {
            guard reached.insert(id).inserted else { continue }
            let definition = functions[id.ordinal]
            guard definition.domainGuard == nil else { return nil }
            let parameters = definition.parameters.map { _ in local() }
            let bindings = Dictionary(uniqueKeysWithValues: zip(definition.parameters.map(\.binder), parameters))
            guard let expression = try body(definition.body, bindings: bindings) else { return nil }
            signatures.append(callSyntax(function(id), parameters.map { _ in "_" }))
            bodies.append("\(callSyntax(function(id), parameters)) == \(expression)")
        }
        let arguments = functions[entry.ordinal].parameters.map { _ in local() }
        // The local functions share the state values supplied by the caller, including substituted names.
        let captured = stateCaptures.sorted { $0.ordinal < $1.ordinal }
        let parameters = arguments + captured.map(stateParameter)
        let declaration = "LOCAL \(callSyntax(name, parameters)) == (LET RECURSIVE \(signatures.joined(separator: ", "))\n    "
            + bodies.joined(separator: "\n    ") + "\n    IN \(callSyntax(function(entry), arguments)))"
        return CheckedCallDefinition(name: name, declaration: declaration, sites: sites, stateCaptures: captured)
    }

    /// A selection predicate may read its candidate, quantifier binders and the already checked domain.
    /// Only total syntax is allowed here, so set comprehension cannot reorder distinct failures.
    private func totalSelectionPredicate(
        _ root: CompiledExpression, member: BinderID, domain: CompiledExpression, value: String
    ) throws -> String? {
        var pending = [root]
        var locals: Set<BinderID> = [member]
        var reads: [(CompiledExpression, BinderID)] = []
        while let node = pending.popLast() {
            switch node.operation {
            case .forAll(let id), .exists(let id): locals.insert(id)
            case .boundValue(let id): reads.append((node, id))
            case .value, .convert, .ifThenElse, .and, .or, .not, .equal, .notEqual, .lessThan, .lessOrEqual,
                 .greaterThan, .greaterOrEqual, .in, .setLiteral, .setDifference, .cardinality:
                break
            default: return nil
            }
            pending += node.children
        }
        var renderer = self
        renderer.expressionOutlines = .init()
        renderer.outlineValues.removeAll()
        renderer.outlineParameters.removeAll()
        for (read, id) in reads where !locals.contains(id) {
            guard case .boundValue(let input) = domain.computation.operation, input == id else { return nil }
            renderer.outlineValues[read] = value
        }
        return try renderer.state(root)
    }

    private func orderedFallibleSites(
        _ expression: CompiledExpression, stateNames: [VariableID: String] = [:]
    ) throws -> [OrderedEvaluationSite]? {
        try orderedFallibleEvaluation(expression, stateNames: stateNames)?.sites
    }

    private func directFoldOutcome(_ expression: CompiledExpression, consumer: String) throws -> DirectFoldOutcome? {
        // These are the same representational conversions that state rendering erases.
        var value = expression
        while case .convert = value.operation, value.children.count == 1 {
            value = value.children[0]
        }
        guard case .foldFunction = value.operation else { return nil }
        return try orderedFallibleEvaluation(value, stateNames: [:], directFoldConsumer: consumer)?.fold
    }

    private func orderedFallibleEvaluation(
        _ expression: CompiledExpression, stateNames: [VariableID: String], directFoldConsumer: String? = nil,
        forArgument: Bool = false
    ) throws -> (sites: [OrderedEvaluationSite], fold: DirectFoldOutcome?)? {
        var checkedFoldCount = 0
        var hasCheckedCall = false
        func foldOperands(_ value: CompiledExpression, parameters: [BinderID]) throws
            -> (inputs: [OrderedEvaluationSite], combinations: [OrderedEvaluationSite])? {
            guard parameters.count == 2, value.children.count == 3,
                  let sequence = try collect(value.children[2]), let base = try collect(value.children[1]),
                  let body = try collect(value.children[0]),
                  !(sequence + base + body).contains(where: { if case .choice = $0 { return true }; return false })
            else { return nil }
            return (sequence + base, body)
        }
        // shortcut: effectful expressions still need path-sensitive outcome rules.
        func collect(_ value: CompiledExpression) throws -> [OrderedEvaluationSite]? {
            switch value.operation {
            case .call:
                guard let outcome = try checkedCallOutcome(value, stateNames: stateNames, forArgument: forArgument) else { return nil }
                hasCheckedCall = true
                return outcome.evaluationSites
            case .convert:
                guard value.children.count == 1 else { return nil }
                return try collect(value.children[0])
            case .domain:
                guard value.children.count == 1, value.children[0].resultType.hasRecordDomain else { return nil }
                return try collect(value.children[0])
            case .recordAccess, .tupleAccess:
                guard value.children.count == 1 else { return nil }
                return try collect(value.children[0])
            case .assertView(let shape):
                guard value.children.count == 1,
                      let preceding = try collect(value.children[0]) else { return nil }
                // The empty tuple belongs to every sequence shape, regardless of its element type.
                if case .sequence = shape {
                    let child = value.children[0].computation
                    switch child.operation {
                    case .tupleLiteral where child.children.isEmpty, .value(.tuple([])): return preceding
                    default: break
                    }
                }
                if let check = try sequenceCheck(shape, input: value.children[0], stateNames: stateNames) {
                    return preceding + [.noMatchingCase(guard_: check)]
                }
                let operand = try state(value.children[0], stateNames: stateNames)
                return preceding + [.noMatchingCase(guard_: try checkedShapePredicate(shape,
                    value: operand, sourceType: value.children[0].resultType))]
            case .ifThenElse:
                guard value.children.count == 3,
                      let condition = try collect(value.children[0]),
                      let selected = try collect(value.children[1]),
                      let unselected = try collect(value.children[2]) else { return nil }
                let predicate = try state(value.children[0], stateNames: stateNames)
                return condition + selected.map { $0.selected(by: predicate, whenTrue: true) }
                    + unselected.map { $0.selected(by: predicate, whenTrue: false) }
            case .and, .or:
                guard value.children.count == 2,
                      let left = try collect(value.children[0]),
                      let right = try collect(value.children[1]) else { return nil }
                let predicate = try state(value.children[0], stateNames: stateNames)
                return left + right.map {
                    $0.selected(by: predicate, whenTrue: value.operation == .and)
                }
            case .choose:
                guard let defined = try choiceDefined(value, stateNames: stateNames) else { return nil }
                return [.choice(guard_: defined)]
            case .functionApply:
                guard value.children.count == 2,
                      case .dictionary = value.children[0].resultType else { return nil }
                var preceding: [OrderedEvaluationSite] = []
                let children = value.operation.evaluatesRightOperandFirst
                    ? Array(value.children.reversed()) : value.children
                for child in children {
                    guard let sites = try collect(child) else { return nil }
                    preceding += sites
                }
                let function = try state(value.children[0], stateNames: stateNames)
                let argument = try state(value.children[1], stateNames: stateNames)
                return preceding + [.functionArgumentOutsideDomain(
                    guard_: "(\(argument) \\in DOMAIN (\(function)))")]
            case .tupleDynamicAccess, .tupleRemoving, .tuplePrefix:
                guard value.children.count == 2 else { return nil }
                var preceding: [OrderedEvaluationSite] = []
                for child in value.children {
                    guard let sites = try collect(child) else { return nil }
                    preceding += sites
                }
                let sequence = try state(value.children[0], stateNames: stateNames)
                let index = try state(value.children[1], stateNames: stateNames)
                let defined = value.operation == .tuplePrefix
                    ? "(\(index) <= Len(\(sequence)))"
                    : "(\(index) \\in DOMAIN (\(sequence)))"
                return preceding + [.sequenceIndexOutOfBounds(
                    guard_: defined,
                    operands: "<<\(index), Len(\(sequence))>>")]
            case .tupleReplacing, .tupleSwapping:
                guard value.children.count == 3 else { return nil }
                var preceding: [OrderedEvaluationSite] = []
                for child in value.children {
                    guard let sites = try collect(child) else { return nil }
                    preceding += sites
                }
                let sequence = try state(value.children[0], stateNames: stateNames)
                // A replacement checks its one index. A swap checks the first index, then the second.
                let indices = value.operation == .tupleReplacing ? value.children[1...1] : value.children[1...2]
                return try preceding + indices.map { child in
                    let index = try state(child, stateNames: stateNames)
                    return .sequenceIndexOutOfBounds(
                        guard_: "(\(index) \\in DOMAIN (\(sequence)))",
                        operands: "<<\(index), Len(\(sequence))>>")
                }
            case .tupleHead, .tupleTail:
                guard value.children.count == 1,
                      let preceding = try collect(value.children[0]) else { return nil }
                let sequence = try state(value.children[0], stateNames: stateNames)
                return preceding + [.emptySequence(guard_: "Len(\(sequence)) > 0")]
            case .foldFunction(let parameters, let direction):
                guard let operands = try foldOperands(value, parameters: parameters) else { return nil }
                guard !operands.inputs.isEmpty || !operands.combinations.isEmpty else { return [] }
                let ordinal = checkedFoldCount
                checkedFoldCount += 1
                guard !operands.combinations.isEmpty else { return operands.inputs }
                let cell = try foldFailureCell(value, parameters: parameters, direction: direction, sites: operands.combinations,
                    ordinal: ordinal, stateNames: stateNames).value
                return operands.inputs + operands.combinations.enumerated().map {
                    $0.element.observingFoldCell(cell, site: $0.offset + 1)
                }
            case .setSum:
                guard value.resultType == .int, value.children.count == 2,
                      case .dictionary = value.children[0].resultType else { return nil }
                var preceding: [OrderedEvaluationSite] = []
                for child in value.children {
                    guard let sites = try collect(child) else { return nil }
                    preceding += sites
                }
                let function = try state(value.children[0], stateNames: stateNames)
                let domain = try state(value.children[1], stateNames: stateNames)
                preceding.append(.functionArgumentOutsideDomain(
                    guard_: "(\(domain) \\subseteq DOMAIN (\(function)))"))
                let sum = try state(value, stateNames: stateNames)
                let minimum = TLAValue.int(.min).description
                let maximum = TLAValue.int(.max).description
                return preceding + [.arithmetic(operation: .summation,
                    guard_: "(\(sum) >= \(minimum) /\\ \(sum) <= \(maximum))",
                    operands: try sortedSummationOperands(value, stateNames: stateNames))]
            case .add, .subtract, .multiply, .negate, .divide, .integerDivide, .modulo, .swiftQuotient, .swiftRemainder:
                guard value.resultType == .int || value.resultType == .unknown,
                      value.children.count == (value.operation == .negate ? 1 : 2) else { return nil }
                var preceding: [OrderedEvaluationSite] = []
                let children = value.operation.evaluatesRightOperandFirst ? Array(value.children.reversed()) : value.children
                for child in children {
                    guard let sites = try collect(child) else { return nil }
                    preceding += sites
                }
                switch value.operation {
                case .divide, .integerDivide, .swiftQuotient, .swiftRemainder:
                    let dividend = try stateSource(value.children[0], stateNames: stateNames)
                    let divisor = try stateSource(value.children[1], stateNames: stateNames)
                    return try preceding + signedDivisionSites(value.operation, dividend: dividend, divisor: divisor)
                case .modulo:
                    let divisor = try stateSource(value.children[1], stateNames: stateNames)
                    let zero = TLAExpressionSource.literal(.int(0))
                    let nonzero = try signedArithmeticNotEqual(divisor, zero)
                    let positive = divisor.infix(.greaterThan, zero)
                    return preceding + [
                        .divisionByZero(guard_: nonzero.description, divisor: divisor.description),
                        .negativeModuloDivisor(guard_: positive.description, divisor: divisor.description)
                    ]
                default:
                    let site = try arithmeticSite(value, stateNames: stateNames)
                    return preceding + [.arithmetic(operation: site.operation,
                        guard_: site.guard_, operands: site.operands)]
                }
            case .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual, .not,
                 .in, .setLiteral, .integerRange, .union, .tupleLiteral, .tupleAppend, .tupleConcatenate, .tupleLength,
                 .cardinality:
                var preceding: [OrderedEvaluationSite] = []
                let children = value.operation.evaluatesRightOperandFirst
                    ? Array(value.children.reversed()) : value.children
                for child in children {
                    guard let sites = try collect(child) else { return nil }
                    preceding += sites
                }
                return preceding
            default:
                return repeatable(value) ? [] : nil
            }
        }
        if let consumer = directFoldConsumer {
            guard case .foldFunction(let parameters, let direction) = expression.operation,
                  let operands = try foldOperands(expression, parameters: parameters), !operands.combinations.isEmpty else { return nil }
            let cell = try foldFailureCell(expression, parameters: parameters, direction: direction, sites: operands.combinations,
                ordinal: checkedFoldCount, stateNames: stateNames, bindingRole: consumer)
            return ([], .init(name: cell.binding, cell: cell.value, inputs: operands.inputs, combinations: operands.combinations))
        }
        guard let sites = try collect(expression) else { return nil }
        if forArgument { return (sites, nil) }
        let hasSpecialFailure = sites.contains {
            switch $0 {
            case .noMatchingCase, .divisionByZero, .negativeModuloDivisor, .functionArgumentOutsideDomain,
                 .sequenceIndexOutOfBounds, .emptySequence: true
            case .arithmetic(operation: .summation, guard_: _, operands: _): true
            default: false
            }
        }
        let hasChoice = sites.contains { if case .choice = $0 { return true }; return false }
        let hasNestedChoice: Bool
        if hasChoice {
            hasNestedChoice = try choiceDefined(expression, stateNames: stateNames) == nil
        } else {
            hasNestedChoice = false
        }
        func hasLazyBranch(_ value: CompiledExpression) -> Bool {
            switch value.operation {
            case .ifThenElse, .and, .or: return true
            default: return value.children.contains(where: hasLazyBranch)
            }
        }
        guard !sites.isEmpty,
              hasCheckedCall || checkedFoldCount > 0 || hasSpecialFailure || hasNestedChoice || hasLazyBranch(expression)
        else { return nil }
        return (sites, nil)
    }

    // FoldRight and its first-failure observation must visit the same physical positions.
    private func foldPosition(_ direction: SequenceFoldDirection, index: String, sequence: String) -> String {
        direction == .left ? "(Len(\(sequence)) - \(index) + 1)" : index
    }

    private func foldFailureCell(
        _ expression: CompiledExpression, parameters: [BinderID], direction: SequenceFoldDirection,
        sites: [OrderedEvaluationSite], ordinal: Int,
        stateNames: [VariableID: String], bindingRole: String = "cell"
    ) throws -> (value: String, binding: String) {
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(layout.declarations.map(\.name)).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName)).union(layout.actions.map(\.renderedName))
            .union(stateNames.values)
        func name(_ role: String) -> String {
            var candidate = "__\(moduleName)_foldObservation_\(role)\(ordinal)"
            while occupied.contains(candidate) { candidate += "_" }
            return candidate
        }
        let setup = name("setup"), suffix = name("suffix"), index = name("index")
        let previous = name("previous"), arguments = name("arguments"), returned = name("returned")
        let member = try binderName(parameters[0]), accumulator = try binderName(parameters[1])
        let children = expression.children
        let sequence = try state(children[2], stateNames: stateNames)
        let base = try state(children[1], stateNames: stateNames)
        let body = try state(children[0], stateNames: stateNames)
        let success = "[site |-> 0, operands |-> <<>>, value |-> \(body)]"
        let selected = sites.enumerated().reversed().reduce(success) { rest, item in
            let (offset, site) = item
            return "(IF \(site.guard_) THEN \(rest) ELSE [site |-> \(offset + 1), "
                + "operands |-> \(site.operands ?? "<<>>"), value |-> <<>>])"
        }
        let result = name("result")
        let position = foldPosition(direction, index: index, sequence: "\(setup)[1]")
        let cell = """
        (CHOOSE \(result) \\in {(LET \(suffix)[\(index) \\in 1..(Len(\(setup)[1]) + 1)] ==
            IF \(index) > Len(\(setup)[1]) THEN [site |-> 0, operands |-> <<>>, value |-> \(setup)[2]]
            ELSE (CHOOSE \(returned) \\in {(LET \(previous) == \(arguments)[2]
                  IN IF \(previous).site # 0 THEN \(previous)
                     ELSE (LET \(member) == \(arguments)[1] \(accumulator) == \(previous).value
                           IN \(selected))) : \(arguments) \\in {<<\(setup)[1][\(position)], \(suffix)[\(index) + 1]>>}} : TRUE)
            IN \(suffix)[1]) : \(setup) \\in {<<\(sequence), \(base)>>}} : TRUE)
        """.split(separator: "\n").joined(separator: " ")
        return (cell, name(bindingRole + "_"))
    }

    private func sortedSummationOperands(
        _ expression: CompiledExpression, stateNames: [VariableID: String] = [:]
    ) throws -> String {
        let function = try state(expression.children[0], stateNames: stateNames)
        let domain = try state(expression.children[1], stateNames: stateNames)
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(layout.declarations.map(\.name)).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName))
            .union(layout.actions.map(\.renderedName))
            .union(stateNames.values)
        var names: [String] = []
        for role in ["index", "candidate", "member"] {
            var name = "__SwiftTLASum_\(role)"
            while occupied.contains(name) || names.contains(name) { name += "_" }
            names.append(name)
        }
        let position = names[0], candidate = names[1], member = names[2]
        let values = "{(\(function))[\(member)] : \(member) \\in (\(domain))}"
        let earlier = "{\(member) \\in (\(domain)) : (\(function))[\(member)] < \(candidate)}"
        let through = "{\(member) \\in (\(domain)) : (\(function))[\(member)] <= \(candidate)}"
        return "[\(position) \\in 1..Cardinality(\(domain)) |-> "
            + "(CHOOSE \(candidate) \\in \(values): "
            + "Cardinality(\(earlier)) < \(position) /\\ \(position) <= Cardinality(\(through)))]"
    }

    private func arithmeticDefined(
        _ value: CompiledExpression, stateNames: [VariableID: String] = [:]
    ) throws -> String? {
        let sites = try arithmeticSites(value, stateNames: stateNames)
        guard !sites.isEmpty else { return nil }
        return sites.count == 1 ? sites[0].guard_ : preceded("TRUE", by: sites.map(\.guard_))
    }

    private func arithmeticSites(
        _ value: CompiledExpression, stateNames: [VariableID: String] = [:]
    ) throws -> [(
        guard_: String, operands: String, operation: NativeMachineEvaluationError.IntegerOperation
    )] {
        // shortcut: only pure checked arithmetic, including total comparisons, is guarded; extend to other fallible expressions.
        guard arithmeticTreeIsRepeatable(value) else { return [] }
        var operations: [CompiledExpression] = []
        func collect(_ expression: CompiledExpression) {
            for child in expression.children { collect(child) }
            switch expression.operation {
            case .add, .subtract, .multiply, .negate: operations.append(expression)
            default: break
            }
        }
        collect(value)
        return try operations.map { try arithmeticSite($0, stateNames: stateNames) }
    }

    private func arithmeticSite(
        _ expression: CompiledExpression, stateNames: [VariableID: String] = [:]
    ) throws -> (
        guard_: String, operands: String, operation: NativeMachineEvaluationError.IntegerOperation
    ) {
        try arithmeticSite(expression.operation, operands: expression.children.map { try stateSource($0, stateNames: stateNames) })
    }

    private func arithmeticSite(
        _ computation: CompiledOperation, operands: [TLAExpressionSource]
    ) throws -> (guard_: String, operands: String, operation: NativeMachineEvaluationError.IntegerOperation) {
        let lhs = operands[0]
        let payload = TLAExpressionSource.tuple(operands)
        let swiftIntMinimum = TLAValue.int(.min).description
        let swiftIntMaximum = TLAValue.int(.max).description
        if case .negate = computation {
            let small = "(\(lhs) >= -1000000000 /\\ \(lhs) <= 1000000000)"
            return ("(IF \(small) THEN TRUE ELSE \(lhs) # \(swiftIntMinimum))", payload.description, .negation)
        }
        let rhs = operands[1]
        if let configuredInt64 {
            let check: (String, NativeMachineEvaluationError.IntegerOperation)? = switch computation {
            case .add: (configuredInt64.canAdd, .addition)
            case .subtract: (configuredInt64.canSubtract, .subtraction)
            case .multiply: (configuredInt64.canMultiply, .multiplication)
            default: nil
            }
            if let (name, operation) = check {
                let guard_ = try TLAExpressionSource.reference(name).applying(operands)
                return (guard_.description, payload.description, operation)
            }
        }
        let smallLimit = computation == .multiply ? 40000 : 1000000000
        let small = "(\(lhs) >= -\(smallLimit) /\\ \(lhs) <= \(smallLimit) /\\ \(rhs) >= -\(smallLimit) /\\ \(rhs) <= \(smallLimit))"
        let exact: String
        let operation: NativeMachineEvaluationError.IntegerOperation
        switch computation {
        case .add:
            operation = .addition
            exact = "(IF \(rhs) > 0 THEN \(lhs) <= \(swiftIntMaximum) - (\(rhs)) ELSE IF \(rhs) < 0 THEN \(lhs) >= \(swiftIntMinimum) - (\(rhs)) ELSE TRUE)"
        case .subtract:
            operation = .subtraction
            exact = "(IF \(rhs) > 0 THEN \(lhs) >= \(swiftIntMinimum) + (\(rhs)) ELSE IF \(rhs) < 0 THEN \(lhs) <= \(swiftIntMaximum) + (\(rhs)) ELSE TRUE)"
        case .multiply:
            operation = .multiplication
            let product = lhs.multiplying(rhs)
            exact = "(\(product) >= \(swiftIntMinimum) /\\ \(product) <= \(swiftIntMaximum))"
        default:
            throw CompiledValueType.diagnostic("rendering.arithmetic", "expected checked arithmetic")
        }
        return ("(IF \(small) THEN TRUE ELSE \(exact))", payload.description, operation)
    }

    private func arithmeticTreeIsRepeatable(_ expression: CompiledExpression) -> Bool {
        switch expression.operation {
        case .add, .subtract, .multiply, .negate:
            return (expression.resultType == .int || expression.resultType == .unknown)
                && expression.children.count == (expression.operation == .negate ? 1 : 2)
                && expression.children.allSatisfy(arithmeticTreeIsRepeatable)
        case .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual, .not,
             .tupleLiteral, .setLiteral, .integerRange:
            return expression.children.allSatisfy(arithmeticTreeIsRepeatable)
        default:
            return repeatable(expression)
        }
    }

    private func signedArithmeticNotEqual(_ lhs: TLAExpressionSource, _ rhs: TLAExpressionSource) throws -> TLAExpressionSource {
        try TLAExpressionSource.assembling([lhs, rhs], spelling: { "\(lhs) # \(rhs)" }) { operands in
            let operation = try OperatorReferenceExprSyntax(validatingSpelling: "#")
            let node = try InfixOperatorExprSyntax(leftOperand: operands[0], operator: operation,
                rightOperand: operands[1], grouping: .byPrecedence)
            // Some legacy operands rely on the surrounding guard's precedence.
            guard node.leftOperand.expressionKind == operands[0].expressionKind,
                  node.rightOperand.expressionKind == operands[1].expressionKind else { return nil }
            return node.expression
        }
    }

    private func signedDivisionSites(_ operation: CompiledOperation, dividend: TLAExpressionSource,
                                     divisor: TLAExpressionSource) throws -> [OrderedEvaluationSite] {
        let nonzero = try signedArithmeticNotEqual(divisor, .literal(.int(0)))
        let ordinaryDivisor = try signedArithmeticNotEqual(divisor, .literal(.int(-1)))
        let notMinimum = try signedArithmeticNotEqual(dividend, .literal(.int(.min)))
        let isSwift = operation == .swiftQuotient || operation == .swiftRemainder
        // TLC can decide this small-integer branch without constructing Int.min.
        let safeDividend = isSwift
            ? dividend.infix(.greaterThanOrEqual, .literal(.int(-2_147_483_647)))
                .ifThen(.literal(.bool(true)), otherwise: notMinimum)
            : notMinimum
        let noOverflow = ordinaryDivisor.ifThen(.literal(.bool(true)), otherwise: safeDividend)
        return [
            .divisionByZero(guard_: nonzero.description, divisor: divisor.description),
            .arithmetic(operation: operation == .swiftRemainder ? .remainder : .division,
                guard_: noOverflow.description,
                operands: TLAExpressionSource.tuple([dividend, divisor]).description)
        ]
    }

    private func signedDivisionBody(dividend: String, divisor: String) throws -> ExprSyntax {
        let lhs = try ExprSyntax.reference(IdentifierSyntax(validating: dividend))
        let rhs = try ExprSyntax.reference(IdentifierSyntax(validating: divisor))
        func negative(_ operand: ExprSyntax) -> ExprSyntax {
            .parentheses(PrefixOperatorExprSyntax(operator: .negative, operand: operand).expression)
        }
        return .parentheses(IfThenElseExprSyntax(condition: .binary(rhs, .lessThan, .integer(0)),
            thenExpression: .binary(negative(lhs), .div, negative(rhs)),
            elseExpression: .binary(lhs, .div, rhs)).expression)
    }

    private func swiftDivisionBody(_ operation: CompiledOperation, dividend: String, divisor: String,
                                   magnitude: String, remainder: String) throws -> ExprSyntax {
        func reference(_ name: String) throws -> ExprSyntax {
            try .reference(IdentifierSyntax(validating: name))
        }
        let lhs = try reference(dividend)
        let rhs = try reference(divisor)
        let modulus = try reference(magnitude)
        let residue = try reference(remainder)
        let zero = ExprSyntax.integer(0)
        let negativeDivisor = ExprSyntax.binary(rhs, .lessThan, zero)
        let negativeRHS = PrefixOperatorExprSyntax(operator: .negative, operand: rhs).expression
        let absoluteDivisor = IfThenElseExprSyntax(condition: negativeDivisor, thenExpression: negativeRHS, elseExpression: rhs)
        let nonzeroResidue = ExprSyntax.binary(residue, .notEqual, zero)
        let dividendIsNegative = ExprSyntax.binary(lhs, .lessThan, zero)
        let roundsAwayFromZero = ExprSyntax.binary(dividendIsNegative, .and, nonzeroResidue,
            grouping: .byPrecedence)
        let signedRemainder = IfThenElseExprSyntax(condition: roundsAwayFromZero,
            thenExpression: .binary(residue, .subtract, modulus), elseExpression: residue).expression
        let result: ExprSyntax
        if operation == .swiftRemainder {
            result = signedRemainder
        } else {
            // Removing the signed residue moves toward zero. The resulting dividend
            // divides exactly, even in TLC's Naturals override for negative operands.
            let exact = ExprSyntax.binary(lhs, .subtract, .parentheses(signedRemainder))
            let quotient = ExprSyntax.binary(.parentheses(exact), .div, modulus)
            let negativeQuotient = PrefixOperatorExprSyntax(operator: .negative, operand: .parentheses(quotient)).expression
            result = IfThenElseExprSyntax(condition: negativeDivisor, thenExpression: negativeQuotient, elseExpression: quotient).expression
        }
        let withResidue = try TLAExpressionSource.syntax(result).binding(remainder,
            to: .syntax(.binary(lhs, .percent, modulus)))
        let withModulus = try withResidue.binding(magnitude, to: .syntax(.parentheses(absoluteDivisor.expression)))
        guard let syntax = withModulus.expression else {
            throw CompiledValueType.diagnostic("rendering.swiftArithmetic", "expected typed signed arithmetic")
        }
        return syntax
    }

    func choiceDefined(_ value: CompiledExpression, stateNames: [VariableID: String] = [:]) throws -> String? {
        if case .not = value.operation, value.children.count == 1 {
            return try choiceDefined(value.children[0], stateNames: stateNames)
        }
        guard case .choose(let binder) = value.operation else { return nil }
        guard value.children.count == 2 else {
            throw CompiledValueType.diagnostic("rendering.choose", "choice requires a domain and predicate")
        }
        // shortcut: only repeatable total operands may be guarded; extend with per-operation proofs.
        guard value.children.allSatisfy(repeatable) else { return nil }
        let name = try binderName(binder)
        let domain = try stateSource(value.children[0], stateNames: stateNames)
        let predicate = try stateSource(value.children[1], stateNames: stateNames)
        return try predicate.quantified(.existential, name: name, in: domain, spacedColon: true).description
    }

    private func repeatable(_ expression: CompiledExpression) -> Bool {
        switch expression.operation {
        case .convert:
            return enums.integerProjectionInput(expression) != nil
        case .value, .stateVariable, .boundValue, .controlLocation,
             .setLiteral, .tupleLiteral, .equal, .notEqual, .lessThan, .lessOrEqual,
             .greaterThan, .greaterOrEqual, .and, .or, .not, .in, .ifThenElse:
            return expression.children.allSatisfy(repeatable)
        default:
            return false
        }
    }

    func temporal(_ property: CompiledTemporal<CompiledStateQuery>) throws -> String {
        try temporalSource(property).description
    }

    func temporalSource(_ property: CompiledTemporal<CompiledStateQuery>) throws -> TLAExpressionSource {
        var result = try temporalSource(property.expression)
        for binding in property.bindings.reversed() {
            result = try result.quantified(.universal, name: binderName(binding.binder),
                in: stateSource(binding.domain), spacedColon: false)
        }
        return result
    }

    func temporal(_ expression: TemporalCondition<CompiledStateQuery>) throws -> String {
        try temporalSource(expression).description
    }

    func temporalSource(_ expression: TemporalCondition<CompiledStateQuery>) throws -> TLAExpressionSource {
        switch expression {
        case .always(let predicate):
            let claim = predicate.expression
            if case .stutteringStep = claim.operation {
                let action = try stateSource(claim)
                let frame = try stateSource(claim.children[0]).parenthesized()
                return try TLAExpressionSource.assembling([action, frame], spelling: { "[][\(action)]_\(frame)" }) {
                    try .alwaysStuttering(action: $0[0], frame: $0[1])
                }
            }
            return try stateSource(claim).prefixed(.always)
        case .eventually(let predicate):
            return try stateSource(predicate.expression).prefixed(.eventually)
        case .alwaysEventually(let predicate):
            return try stateSource(predicate.expression).prefixed(.eventually).prefixed(.always)
        case .eventuallyAlways(let predicate):
            return try stateSource(predicate.expression).prefixed(.always).prefixed(.eventually)
        case .leadsTo(let source, let target):
            return try stateSource(source.expression).infix(.leadsTo, stateSource(target.expression)).parenthesized()
        case .all(let conditions):
            let items = try conditions.map(temporalSource)
            guard !items.isEmpty else { return .literal(.bool(true)) }
            return TLAExpressionSource.joined(items, by: .and).parenthesized()
        case .conditional(let predicate, let yes, let no):
            return try stateSource(predicate.expression).ifThen(temporalSource(yes), otherwise: temporalSource(no))
        }
    }

    func formalDefinition(_ id: OperatorID) throws -> String {
        guard let definition = operators[id] else { throw missing("operator", id.ordinal) }
        let name = try operatorName(definition.id)
        let parameters = try definition.parameters.map(formalParameter).joined(separator: ", ")
        return "\(name)\(parameters.isEmpty ? "" : "(\(parameters))") == \(try state(definition.body))"
    }

    /// The forward declarations that make cycles in an imported module's own definitions valid TLA+.
    func formalRecursionDeclarations(_ ids: ArraySlice<OperatorID>) throws -> [String] {
        let signatures = try ids.compactMap { id -> String? in
            guard let operation = operators[id] else { throw missing("operator", id.ordinal) }
            guard operation.isRecursive else { return nil }
            guard !operation.parameters.contains(where: {
                if case .operator = $0 { return true }
                return false
            }) else {
                throw CompiledValueType.diagnostic("rendering.recursion",
                    "a recursive formal definition must take only value parameters")
            }
            return try recursiveSignature(operation)
        }
        return signatures.isEmpty ? [] : ["RECURSIVE \(signatures.joined(separator: ", "))"]
    }

    private func recursiveSignature(_ operation: CompiledOperatorDefinition) throws -> String {
        let name = try operatorName(operation.id)
        let slots = Array(repeating: "_", count: operation.parameters.count).joined(separator: ", ")
        return slots.isEmpty ? name : "\(name)(\(slots))"
    }

    func recursiveFunction(_ id: OperatorID) throws -> (declaration: String, body: String) {
        guard let function = operators[id] else { throw missing("recursive function", id.ordinal) }
        let name = try operatorName(function.id)
        let parameters = try function.parameters.map(formalParameter)
        return (
            declaration: "RECURSIVE \(name)(\(parameters.map { _ in "_" }.joined(separator: ", ")))",
            body: "\(name)(\(parameters.joined(separator: ", "))) == \(try state(function.body))"
        )
    }

    func fairness(
        _ condition: CompiledFairnessCondition,
        variables: [String],
        actionCalls: [CompiledActionCall: String]
    ) throws -> TLAExpressionSource {
        let fields = variables.map(TLAExpressionSource.reference)
        let frame = try condition.projection.map { try stateSource($0).parenthesized() }
            ?? (fields.count == 1 ? fields[0] : .tuple(fields))
        let strength: FairnessExprSyntax.Strength = condition.isStrong ? .strong : .weak
        func fair(_ action: TLAExpressionSource) throws -> TLAExpressionSource {
            try TLAExpressionSource.assembling([frame, action], spelling: { "\(strength.rawValue)\(frame)(\(action))" }) {
                try FairnessExprSyntax(strength, frame: $0[0], action: $0[1]).expression
            }
        }
        let action: TLAExpressionSource
        switch condition.scope {
        case .next:
            if let value = condition.preserved {
                let unchanged = try stateSource(value).parenthesized().prefixed(.unchanged, separator: " ")
                action = TLAExpressionSource.reference("Next").infix(.and, unchanged)
            } else {
                action = .reference("Next")
            }
        case .action(let id):
            action = try actionReferenceSource(id)
        case .actionGroup(let ids):
            action = try TLAExpressionSource.joined(ids.map { try actionReferenceSource($0) }, by: .or).parenthesized()
        case .actionCall(let call):
            guard let name = actionCalls[call] else { throw missing("action", call.action.ordinal) }
            action = .reference(name)
        case .actionCallGroup:
            throw missing("unexpanded process fairness group", 0)
        case .eachAction(let id):
            let bindings = actions[id.ordinal].bindings
            let parameters = try bindings.map { try binderName($0.binder) }
            let callee = TLAExpressionSource.reference(layout.actions[id.ordinal].renderedName)
            var result = try fair(callee.applying(parameters.map(TLAExpressionSource.reference)))
            for (parameter, binding) in zip(parameters, bindings).reversed() {
                result = try result.quantified(.universal, name: parameter, in: stateSource(binding.domain), spacedColon: false)
            }
            return result
        case .eachActionGroup(let ids):
            guard let first = ids.first, let actor = actions[first.ordinal].bindings.first else {
                throw missing("process fairness group", 0)
            }
            let actorName = try binderName(actor.binder)
            let suffixNames = try ids.flatMap { id in
                try actions[id.ordinal].bindings.dropFirst().map { try binderName($0.binder) }
            }
            let outer = suffixNames.contains(actorName)
                ? StateExpr.freshBoundName(actorName, avoiding: reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values))
                : actorName
            let calls = try ids.map { id in
                let arguments = actions[id.ordinal].bindings
                let names = try arguments.map { try binderName($0.binder) }
                let callee = TLAExpressionSource.reference(layout.actions[id.ordinal].renderedName)
                var call = try callee.applying(([outer] + names.dropFirst()).map(TLAExpressionSource.reference))
                for (name, binding) in zip(names, arguments).dropFirst().reversed() {
                    call = try call.quantified(.existential, name: name, in: stateSource(binding.domain), spacedColon: false)
                }
                if arguments.count > 1, names[0] != outer {
                    call = try call.binding(names[0], to: .reference(outer))
                }
                return call
            }
            let group = calls.count == 1 ? calls[0] : TLAExpressionSource.joined(calls, by: .or).parenthesized()
            return try fair(group).quantified(.universal, name: outer, in: stateSource(actor.domain), spacedColon: false)
        }
        return try fair(action)
    }

    func refinement(_ refinement: CompiledRefinement) throws -> String {
        guard let instance = layout.moduleInstances.first(where: { $0.id == refinement.instance }) else {
            throw missing("module instance", refinement.instance.ordinal)
        }
        let target: String
        switch refinement.operator {
        case .spec:
            let abstract = refinement.abstract
            if abstract.layout.variables.isEmpty, abstract.semantics.behavior.actions.isEmpty,
               let operation = bindings.sourceOperators["\(instance.namespace)!Spec"] {
                return "\(refinement.name) == \(try operatorName(operation))"
            }
            target = "Spec"
        case .liveSpec: target = "LiveSpec"
        case .liveSpecEquals: target = "LiveSpecEquals"
        }
        return "\(refinement.name) == \(instance.formalName)!\(target)"
    }

    func formalModuleReplacement(_ replacement: CompiledFormalModuleReplacement) throws -> String {
        "\(replacement.definitionName) == \(try state(replacement.expression))"
    }

    func moduleInstance(_ instance: CompiledModuleInstance) throws -> TLAModuleSource.Section {
        guard let layout = layout.moduleInstances.first(where: { $0.id == instance.id }) else {
            throw missing("module instance", instance.id.ordinal)
        }
        return try instanceDeclaration(layout, arguments: instance.arguments)
    }

    /// Only successful, mandatory reads on the left of a short circuit establish a view.
    /// Rebuild rendering nodes per occurrence: the same IR child may also occur on an unchecked path.
    func invariantPredicate(_ root: CompiledExpression) throws -> TLAExpressionSource {
        typealias View = [UInt8]
        typealias Scope = (binders: Set<BinderID>, views: Set<View>)
        struct Visit {
            var node: CompiledExpression
            let scope: Scope
            var children: Range<Int> = 0..<0
        }

        func view(_ node: CompiledExpression, binders: Set<BinderID>) throws -> View? {
            guard case .assertView(.record) = node.operation else { return nil }
            var reads = node.children
            while let read = reads.popLast() {
                switch read.operation {
                case .value, .stateVariable: break
                case .boundValue(let id) where binders.contains(id): break
                case .functionApply, .recordAccess, .tupleAccess, .convert:
                    reads.append(contentsOf: read.children)
                default: return nil
                }
            }
            // Match the actual operand AND the full emitted predicate, including formal UTF-8 names.
            return Array(try state(node).utf8)
        }

        func strict(_ op: CompiledOperation) -> Bool {
            switch op {
            case .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual,
                 .recordAccess, .tupleAccess, .convert, .not: true
            default: false
            }
        }

        var visits = [Visit(node: root, scope: ([], []))]
        var index = 0
        while index < visits.count {
            let node = visits[index].node
            let scope = visits[index].scope
            let start = visits.count
            switch node.operation {
            case .forAll(let binder), .exists(let binder):
                visits.append(Visit(node: node.children[0], scope: scope))
                visits.append(Visit(node: node.children[1], scope: (scope.binders.union([binder]), [])))
            case .and, .or:
                var right = scope
                var required = [node.children[0]]
                while let child = required.popLast() {
                    if let established = try view(child, binders: scope.binders) {
                        right.views.insert(established)
                    } else if strict(child.operation) {
                        required.append(contentsOf: child.children)
                    }
                }
                visits.append(Visit(node: node.children[0], scope: scope))
                visits.append(Visit(node: node.children[1], scope: right))
            case .ifThenElse:
                for child in node.children { visits.append(Visit(node: child, scope: scope)) }
            case .assertView:
                if !scope.views.isEmpty, let key = try view(node, binders: scope.binders),
                   scope.views.contains(key) {
                    // The renderer erases convert, retaining the checked result type for its parent.
                    visits[index].node = .init(operation: .convert, resultType: node.resultType, children: node.children)
                }
            default:
                if strict(node.operation) || node.operation == .functionApply {
                    for child in node.children { visits.append(Visit(node: child, scope: scope)) }
                }
            }
            visits[index].children = start..<visits.count
            index += 1
        }
        for index in visits.indices.reversed() {
            let range = visits[index].children
            guard !range.isEmpty else { continue }
            let node = visits[index].node
            let children = range.map { visits[$0].node }
            if children != node.children {
                visits[index].node = .init(operation: node.operation, resultType: node.resultType, children: children)
            }
        }
        return try stateSource(visits[0].node)
    }

    func state(_ expression: CompiledExpression, stateNames: [VariableID: String] = [:]) throws -> String {
        try stateSource(expression, stateNames: stateNames).description
    }

    func stateSource(_ expression: CompiledExpression, stateNames: [VariableID: String] = [:]) throws -> TLAExpressionSource {
        var operand = expression
        while operand.operation == .convert { operand = operand.children[0] }
        if let local = outlineValues[operand] { return .reference(local) }
        if let input = outlineParameters[operand.operation] { return .reference(input) }
        switch operand.operation {
        case .value(.integer(let value)) where configuredInt64 != nil: return .syntax(ConfiguredInt64.literalSyntax(value))
        case .value(let value):
            return try .literal(RenderedSpecification.renamingModelValues(value.rendered(using: layout),
                names: modelValueSymbols))
        case .stateVariable(let variable): return try .reference(stateNames[variable] ?? variableName(variable))
        case .boundValue(let binder): return try .reference(binderName(binder))
        default: return try compositeState(operand, stateNames: stateNames)
        }
    }

    private func compositeState(_ expression: CompiledExpression, stateNames: [VariableID: String]) throws -> TLAExpressionSource {
        var tasks = [StateRenderingTask.expression(expression)]
        var parts: [TLAExpressionSource] = []
        let occupied = reservedNames.union(bindings.binders.values).union(bindings.operatorNames.values)
            .union(layout.declarations.map(\.name)).union(layout.variables.map(\.formalName))
            .union(layout.properties.map(\.formalName))
            .union(layout.actions.map(\.renderedName))
            .union(stateNames.values)
        var nextDivisionName = 0
        var nextLocalName = 0

        func divisionName(_ role: String) -> String {
            var name = "__\(moduleName)_\(role)\(nextDivisionName)"
            nextDivisionName += 1
            while occupied.contains(name) { name += "_" }
            return name
        }

        func localName(_ role: String) -> String {
            var name = "__\(moduleName)_\(role)\(nextLocalName)"
            nextLocalName += 1
            while occupied.contains(name) { name += "_" }
            return name
        }

        func scheduleCall(
            _ name: String, _ arguments: [CompiledExpression], captures: [TLAExpressionSource] = [],
            explicitEmptyList: Bool = false
        ) {
            tasks.append(.application(.reference(name), start: parts.count, explicitEmptyList: explicitEmptyList))
            tasks.append(contentsOf: captures.reversed().map(StateRenderingTask.source))
            tasks.append(contentsOf: arguments.reversed().map(StateRenderingTask.operand))
        }

        func schedule(_ operation: CompiledOperation, _ operands: [CompiledExpression]) throws {
            if let configuredInt64 {
                let name: String? = switch operation {
                case .add: configuredInt64.add
                case .subtract: configuredInt64.subtract
                case .multiply: configuredInt64.multiply
                case .lessThan: configuredInt64.less
                case .lessOrEqual: configuredInt64.lessEqual
                case .greaterThan: configuredInt64.greater
                case .greaterOrEqual: configuredInt64.greaterEqual
                default: nil
                }
                if let name {
                    guard operands.count == 2 else {
                        throw CompiledValueType.diagnostic("rendering.int64", "expected two operands")
                    }
                    scheduleCall(name, operands)
                    return
                }
            }
            if operation.constructsExpression {
                tasks.append(.construct(operation, start: parts.count))
                tasks.append(contentsOf: operands.reversed().map(StateRenderingTask.operand))
                return
            }
            let syntax = try operation.tlaSyntax(operandCount: operands.count,
                binderName: binderName, recordName: { localName("record") })
            for part in syntax.reversed() {
                switch part {
                case .text(let text): tasks.append(.text(text))
                case .operand(let index): tasks.append(.expression(operands[index]))
                }
            }
        }

        func schedule(_ scheduled: [StateRenderingTask]) {
            tasks.append(contentsOf: scheduled.reversed())
        }

        while let task = tasks.popLast() {
            switch task {
            case .text(let text):
                parts.append(.text(text))
            case .source(let source):
                parts.append(source)
            case .operand(let member):
                tasks.append(.finishOperand(start: parts.count))
                tasks.append(.expression(member))
            case .finishOperand(let start):
                if parts.count != start + 1 {
                    let text = parts[start...].map(\.description).joined()
                    parts.replaceSubrange(start..., with: [.text(text)])
                }
            case .construct(let operation, let start):
                let operands = Array(parts[start...])
                parts.removeSubrange(start...)
                if operation == .multiply, operands.count == 2 {
                    parts.append(operands[0].multiplying(operands[1]).parenthesized())
                    continue
                }
                let nodes = operands.compactMap(\.expression)
                if nodes.count == operands.count, let syntax = try operation.constructed(nodes, binderName: binderName) {
                    parts.append(.syntax(syntax))
                } else {
                    // A legacy child or unsupported spelling keeps the original template
                    // and its operand order. Never parse that text to synthesize a node.
                    let template = try operation.tlaSyntax(operandCount: operands.count,
                        binderName: binderName, recordName: { localName("record") })
                    for part in template {
                        switch part {
                        case .text(let text): parts.append(.text(text))
                        case .operand(let i): parts.append(operands[i])
                        }
                    }
                }
            case .application(let callee, let start, let explicitEmptyList):
                let application = try callee.applying(Array(parts[start...]), explicitEmptyList: explicitEmptyList)
                parts.replaceSubrange(start..., with: [application])
            case .finishSignedArithmetic(let dividend, let divisor, let start):
                // The worklist retains legacy operands as fragments. Collapse this
                // span only when each input took one typed slot between its delimiters.
                guard parts.count == start + 7, parts[start + 1].expression != nil, parts[start + 3].expression != nil else { continue }
                let inner = try parts[start + 5].binding(divisor, to: parts[start + 3])
                let division = try inner.binding(dividend, to: parts[start + 1])
                parts.replaceSubrange(start..., with: [division])
            case .finishSet(let start):
                let set: TLAExpressionSource
                if let configuredInt64 {
                    let keyed = try parts[start...].map { operand in
                        if let syntax = operand.expression { return (try configuredInt64.checkingView(syntax), operand) }
                        return (try configuredInt64.checkingView(operand.description), operand)
                    }
                    set = .set(keyed.sorted { $0.0 < $1.0 }.map { $0.1 })
                } else {
                    set = .orderedSet(Array(parts[start...]))
                }
                parts.replaceSubrange(start..., with: [set])
            case .formalArgument(let argument):
                switch argument {
                case .value(let value): tasks.append(.expression(value))
                case .operator(let operation): tasks.append(.formalOperator(operation))
                }
            case .formalOperator(let operation):
                switch operation {
                case .lambda(let id, _):
                    guard let lambda = operators[id] else { throw missing("lambda", id.ordinal) }
                    parts.append(.text("LAMBDA \(try lambda.parameters.map(formalParameter).joined(separator: ", ")) : "))
                    tasks.append(.expression(lambda.body))
                case .reference(let id, _):
                    parts.append(try .reference(operatorName(id)))
                }
            case .localOperator(let operation):
                let name = try operatorName(operation.id)
                let parameters = try operation.parameters.map(formalParameter).joined(separator: ", ")
                if let domain = operation.domain, case .value(let parameter, _) = operation.parameters.first {
                    parts.append(.text("\(name)[\(try binderName(parameter)) \\in "))
                    schedule([.expression(domain), .text("] == "), .expression(operation.body)])
                } else {
                    parts.append(.text("\(name)\(parameters.isEmpty ? "" : "(\(parameters))") == "))
                    tasks.append(.expression(operation.body))
                }
            case .checkedView(let shape, let sourceType, let start):
                let operand = parts[start...].map(\.description).joined()
                parts.removeSubrange(start...)
                var name = "_checkedValue"
                let shapeNames = String(describing: shape)
                while operand.contains(name) || shapeNames.contains(name) { name += "_" }
                let predicate = try checkedShapePredicate(shape, value: name, sourceType: sourceType,
                    recordInput: groupTotalRecordFields ? sourceType : nil)
                parts.append(.text("(LET \(name) == \(operand) IN CASE \(predicate) -> \(name))"))
            case .expression(let expression):
                if let local = outlineValues[expression] { parts.append(.reference(local)); continue }
                if let index = expressionOutlines.uses[expression] {
                    let arguments = try expressionOutlines.definitions[index].inputs.map {
                        try stateSource($0, stateNames: stateNames)
                    }
                    let callee = TLAExpressionSource.reference("\(outlinePrefix)\(index)")
                    parts.append(try callee.applying(arguments, explicitEmptyList: true))
                    continue
                }
                switch expression.operation {
                case .setMap, .unionAll:
                    if let fields = cartesianRecordFields(expression) {
                        var rendered: [StateRenderingTask] = [.text("[")]
                        for (index, field) in fields.enumerated() {
                            if index > 0 { rendered.append(.text(", ")) }
                            rendered.append(.text("\(field.name): "))
                            rendered.append(.expression(field.domain))
                        }
                        rendered.append(.text("]"))
                        schedule(rendered)
                    } else {
                        try schedule(expression.operation, expression.children)
                    }
                case .setLiteral:
                    tasks.append(.finishSet(start: parts.count))
                    tasks.append(contentsOf: expression.children.reversed().map(StateRenderingTask.operand))
                case .assertView(let shape):
                    let value = expression.children[0]
                    if let check = try sequenceCheck(shape, input: value, stateNames: stateNames) {
                        parts.append(.text("(CASE \(check) -> \(try state(value, stateNames: stateNames)))"))
                        continue
                    }
                    tasks.append(.checkedView(shape, sourceType: value.resultType, start: parts.count))
                    tasks.append(.expression(value))
                case .variantSwitch(let arms):
                    // CASE on the tag; the arms are disjoint and cover every case, so the CASE needs no OTHER.
                    let subject = expression.children[0]
                    func field(_ name: String) -> String { isTLARecordFieldName(name) ? ".\(name)" : "[\(TLAValue.string(name))]" }
                    var rendered: [StateRenderingTask] = [.text("(CASE ")]
                    for (index, (arm, body)) in zip(arms, expression.children.dropFirst()).enumerated() {
                        if index > 0 { rendered.append(.text(" [] ")) }
                        rendered += [.text("("), .expression(subject),
                                     .text(")\(field(CompiledVariantCase.tagField)) = \(TLAValue.string(arm.caseName)) -> ")]
                        let bound = arm.binders.enumerated().compactMap { offset, binder in binder.map { (offset, $0) } }
                        guard !bound.isEmpty else { rendered.append(.expression(body)); continue }
                        rendered.append(.text("(LET "))
                        for (position, (offset, binder)) in bound.enumerated() {
                            let payload = arm.payloadField(offset)
                            rendered += [.text("\(position > 0 ? " " : "")\(try binderName(binder)) == ("), .expression(subject),
                                         .text(")\(field(payload.field))\(payload.position.map { "[\($0)]" } ?? "")")]
                        }
                        rendered += [.text(" IN "), .expression(body), .text(")")]
                    }
                    rendered.append(.text(")"))
                    schedule(rendered)
                case .nextState, .stutteringStep:
                    try schedule(expression.operation, expression.children)
                case .value, .stateVariable, .boundValue:
                    parts.append(try stateSource(expression, stateNames: stateNames))
                case .integerSet: parts.append(.reference("Int"))
                case .stringSet: parts.append(.syntax(BuiltinSetExprSyntax(.string).expression))
                case .typeParameterValues(let name): parts.append(.reference(name))
                case .checkingRegister(let id):
                    parts.append(try TLAExpressionSource.reference("TLCGet").applying([.literal(.int(id.ordinal))]))
                case .checkingLevel:
                    parts.append(try TLAExpressionSource.reference("TLCGet").applying([.literal(.string("level"))]))
                case .checkingDiameter:
                    let getter = try ExprSyntax.reference(IdentifierSyntax(validating: "TLCGet"))
                    let get = try OperatorApplicationExprSyntax(base: getter, arguments: [TLAValue.stringSyntax("stats")]).expression
                    let field = try RecordFieldNameSyntax(validating: "diameter")
                    parts.append(.syntax(MemberAccessExprSyntax(base: get, fieldName: field).expression))
                case .setCheckingRegister(let id):
                    tasks.append(.application(.reference("TLCSet"), start: parts.count, explicitEmptyList: false))
                    tasks.append(.operand(expression.children[0]))
                    tasks.append(.source(.literal(.int(id.ordinal))))
                case .controlLocation(let location):
                    guard let resolved = layout.controlLocation(location) else { throw missing("control location", location.ordinal) }
                    parts.append(.literal(.string(resolved.formalName)))
                case .operatorReference(let operation): parts.append(try .reference(operatorName(operation)))
                case .enabledAction(let id):
                    if let argument = expression.children.first {
                        guard actions[id.ordinal].bindings.count == 1, let binding = actions[id.ordinal].bindings.first else { throw missing("unary action", id.ordinal) }
                        let name = layout.actions[id.ordinal].renderedName
                        schedule([.text("(IF "), .expression(argument), .text(" \\in "), .expression(binding.domain),
                            .text(" THEN ENABLED \(name)("), .expression(argument), .text(") ELSE FALSE)")])
                    } else {
                        parts.append(.text("ENABLED \(try actionReference(id))"))
                    }
                case .convert:
                    tasks.append(.expression(expression.children[0]))
                case .call(let id):
                    let name = try resolvedFunctionName(id)
                    guard expression.children.count == functions[id.ordinal].parameters.count else {
                        throw missing("resolved function arguments", id.ordinal)
                    }
                    var passed = expression.children
                    if let plan = operatorParameters {
                        // Values captured by a callback are read where its LAMBDA is written.
                        passed.removeLast(plan.callbackCaptureCounts[id] ?? 0)
                        if let context = renderingFunction, let parameter = plan.parameterCalls[context]?[id] {
                            let arguments = Array(passed.prefix(plan.ownParameterCounts[id] ?? passed.count))
                            try scheduleCall(plan.parameterName(parameter), arguments, explicitEmptyList: true)
                            continue
                        }
                        if let slots = plan.signatures[id] {
                            let values = passed.map(StateRenderingTask.expression)
                            let arguments = try declaredParameters(slots, values: values) { parameter, _ in
                                if let context = renderingFunction, let forwarded = plan.forwarded[context]?[id]?[parameter] {
                                    return .text(try plan.parameterName(forwarded))
                                }
                                return .text(try callbackText(plan.arguments[id]?[parameter], stateNames: stateNames))
                            } + (try functionStateParameters(id, stateNames: stateNames)).map {
                                StateRenderingTask.text(try stateNames[$0] ?? variableName($0))
                            }
                            parts.append(.text(name + "("))
                            var separated: [StateRenderingTask] = []
                            for (index, argument) in arguments.enumerated() {
                                if index > 0 { separated.append(.text(", ")) }
                                separated.append(argument)
                            }
                            schedule(separated + [.text(")")])
                            continue
                        }
                    }
                    if let captured = localDefinitions.captures[id] {
                        guard localsInScope.contains(id) else {
                            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                                path: "functions[\(id.ordinal)]", expected: "a call inside the LET that declares the local",
                                actual: "a call outside the definition that holds the local in place",
                                nextSafeAction: "Report this compiler defect; no generated output is safe to use.")
                        }
                        passed.removeLast(captured.count)
                    }
                    let captures: [TLAExpressionSource] = try functionStateParameters(id, stateNames: stateNames).map {
                        try .reference(stateNames[$0] ?? variableName($0))
                    }
                    scheduleCall(name, passed, captures: captures)
                case .checkedCall:
                    throw missing("resolved function", 0)
                case .operatorApplication(.lambda(let id, _), let arguments):
                    guard let lambda = operators[id] else { throw missing("lambda", id.ordinal) }
                    var rendered: [StateRenderingTask] = []
                    for (parameter, argument) in zip(lambda.parameters, arguments) {
                        rendered.append(.text("LET \(try formalParameter(parameter)) == "))
                        rendered.append(.formalArgument(argument))
                        rendered.append(.text(" IN "))
                    }
                    parts.append(.text("("))
                    rendered.append(.expression(lambda.body))
                    rendered.append(.text(")"))
                    schedule(rendered)
                case .operatorApplication(.reference(let operation, _), let arguments):
                    parts.append(.text(try operatorName(operation)))
                    if arguments.isEmpty == false {
                        var rendered: [StateRenderingTask] = []
                        for (index, argument) in arguments.enumerated() {
                            if index > 0 { rendered.append(.text(", ")) }
                            rendered.append(.formalArgument(argument))
                        }
                        parts.append(.text("("))
                        rendered.append(.text(")"))
                        schedule(rendered)
                    }
                case .letIn(let ids):
                    let body = expression.children[0]

                    let operations = try ids.map { id in
                        guard let operation = operators[id] else {
                            throw missing("local operator", id.ordinal)
                        }
                        return operation
                    }
                    if operations.isEmpty {
                        tasks.append(.expression(body))
                        continue
                    }
                    let recursiveDeclarations = try operations
                        .filter { $0.isRecursive && $0.domain == nil }
                        .map(recursiveSignature)
                        .joined(separator: ", ")
                    parts.append(.text("(LET "))
                    if recursiveDeclarations.isEmpty == false {
                        parts.append(.text("RECURSIVE \(recursiveDeclarations)\n    "))
                    }
                    var rendered: [StateRenderingTask] = []
                    for (index, operation) in operations.enumerated() {
                        if index > 0 { rendered.append(.text("\n    ")) }
                        rendered.append(.localOperator(operation))
                    }
                    rendered.append(.text("\nIN "))
                    rendered.append(.expression(body))
                    rendered.append(.text(")"))
                    schedule(rendered)
                case .divide, .integerDivide, .swiftQuotient, .swiftRemainder:
                    guard expression.children.count == 2 else {
                        throw CompiledValueType.diagnostic("rendering.divide", "integer division requires two operands")
                    }
                    let dividend = divisionName("dividend")
                    let divisor = divisionName("divisor")
                    let body: ExprSyntax
                    if expression.operation == .swiftQuotient || expression.operation == .swiftRemainder {
                        body = try swiftDivisionBody(expression.operation, dividend: dividend, divisor: divisor,
                            magnitude: divisionName("modulus"), remainder: divisionName("residue"))
                    } else {
                        body = try signedDivisionBody(dividend: dividend, divisor: divisor)
                    }
                    let start = parts.count
                    parts.append(.text("(LET \(dividend) == "))
                    schedule([.expression(expression.children[0]), .text(" IN (LET \(divisor) == "),
                        .expression(expression.children[1]), .text(" IN "), .source(.syntax(body)), .text("))"),
                        .finishSignedArithmetic(dividend: dividend, divisor: divisor, start: start)])
                case .foldFunction(let binders, let direction):
                    guard binders.count == 2, expression.children.count == 3 else {
                        throw CompiledValueType.diagnostic("rendering.fold", "sequence fold requires two parameters, a body, a base, and a sequence")
                    }
                    finiteCandidateCache.usesFoldRight = true
                    parts.append(.text("\(foldRightNames["FoldRight"]!)(LAMBDA \(try binders.map(binderName).joined(separator: ", ")) : "))
                    let (body, base, sequence) = (expression.children[0], expression.children[1], expression.children[2])
                    if direction == .left {
                        let input = localName("reduceInput"), index = localName("reduceIndex")
                        let position = foldPosition(direction, index: index, sequence: input)
                        let reverse = " IN [\(index) \\in 1..Len(\(input)) |-> \(input)[\(position)]])"
                        schedule([.expression(body), .text(", (LET \(input) == "), .expression(sequence),
                                  .text(reverse + ", "), .expression(base), .text(")")])
                    } else {
                        schedule([.expression(body), .text(", "), .expression(sequence), .text(", "), .expression(base), .text(")")])
                    }
                case .choose(let binder) where expression.resultType == .int || expression.resultType == .bool
                    || expression.resultType == .array(.int) || expression.resultType == .array(.bool)
                    || expression.resultType == .string || choiceMembers(expression) != nil:
                    guard expression.children.count == 2 else {
                        throw CompiledValueType.diagnostic("rendering.choose", "choice requires a domain and predicate")
                    }
                    let member = try binderName(binder)
                    let candidates = localName("choiceCandidates")
                    let other = localName("choiceOther")
                    let least: String
                    if let ordered = try canonicalLeastPredicate(expression.resultType, member, other) {
                        least = ordered
                    } else if let members = choiceMembers(expression) {
                        least = try rankedLeastPredicate(members, member, other)
                    } else if expression.resultType == .string,
                              let ordered = try canonicalLeastPredicate(.string, member, other, dynamicStrings: true) {
                        least = ordered
                    } else if expression.resultType == .array(.int) || expression.resultType == .array(.bool) {
                        let index = localName("choiceIndex")
                        let prefix = localName("choicePrefix")
                        least = sequenceLeast(member, other, integerElements: expression.resultType == .array(.int),
                                              index: index, prefix: prefix)
                    } else {
                        throw CompiledValueType.diagnostic("rendering.choose", "choice has no finite member order")
                    }
                    parts.append(.text("(LET \(candidates) == {\(member) \\in "))
                    schedule([.expression(expression.children[0]), .text(" : "),
                        .expression(expression.children[1]),
                        .text("} IN (CHOOSE \(member) \\in \(candidates) : (\\A \(other) \\in \(candidates) : \(least))))")])
                case .add, .subtract, .multiply, .modulo, .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual, .and, .or, .in, .subset, .union, .intersection, .setDifference, .tupleDynamicAccess, .tupleAppend, .tupleConcatenate, .tupleRemoving, .tuplePrefix, .sequenceSelect, .functionApply, .functionSet, .randomSubset, .randomElement, .setSum, .integerRange, .negate, .not, .printT, .printReturning, .cardinality, .powerSet, .sequenceSet, .tupleLength, .tupleHead, .tupleTail, .domain, .sequenceFromSet, .sequenceFromFunction, .ifThenElse, .setFilter, .tupleLiteral, .tupleAccess, .recordLiteral, .recordAccess, .functionLiteral, .except, .caseExpr, .forAll, .exists, .choose, .letValue:
                    try schedule(expression.operation, expression.children)
                case .tupleReplacing, .tupleSwapping:
                    try schedule(expression.operation, expression.children)

                }
            }
        }
        if parts.count == 1 { return parts[0] }
        return .text(parts.map(\.description).joined())
    }

    private func choiceMembers(_ type: CompiledValueType) -> [CompiledValue]? {
        switch type {
        case .finite(let members): return members.isEmpty ? nil : members
        case .named(let name):
            guard let members = enums.cases[name]?.map(\.value), !members.isEmpty else { return nil }
            return members
        default: return nil
        }
    }

    private func choiceMembers(_ expression: CompiledExpression) -> [CompiledValue]? {
        if let members = choiceMembers(expression.resultType) { return members }
        // shortcut: only closed values with exact Swift/TLA identity have a renderable rank; dynamic domains need a general value order.
        let supportsClosedRank: Bool
        switch expression.resultType {
        case .string, .unknown, .array, .tuple: supportsClosedRank = true
        default: supportsClosedRank = false
        }
        guard supportsClosedRank, let domain = expression.children.first else { return nil }
        return closedChoiceMembers(domain)
    }

    private func closedChoiceMembers(_ domain: CompiledExpression) -> [CompiledValue]? {
        let domainValue = domain.computation
        let members: [CompiledValue]
        switch domainValue.operation {
        case .value(.set(let values)):
            members = Array(values)
        case .setLiteral:
            members = domainValue.children.compactMap(closedChoiceMember)
            guard members.count == domainValue.children.count else { return nil }
        default:
            return nil
        }
        guard !members.isEmpty, members.allSatisfy(choiceMemberHasExactIdentity) else { return nil }
        return Array(Set(members)).sorted()
    }

    private func parameterChoiceMembers(_ domain: CompiledExpression) -> [CompiledValue]? {
        if let cached = finiteCandidateCache.members[domain] { return cached.values }
        let members = computedParameterChoiceMembers(domain)
        finiteCandidateCache.members[domain] = members.map(FiniteCandidateMembers.values) ?? .unavailable
        return members
    }

    private func computedParameterChoiceMembers(_ domain: CompiledExpression) -> [CompiledValue]? {
        if case .boundValue(let binder) = domain.computation.operation {
            return directParameterChoiceMembers(binder)
        }
        guard case .domain = domain.computation.operation,
              domain.computation.children.count == 1,
              let selected = domain.computation.children.first?.computation,
              case .tupleDynamicAccess = selected.operation,
              selected.children.count == 2,
              case .boundValue(let parameter) = selected.children[0].computation.operation,
              case .value(.integer) = selected.children[1].computation.operation,
              let parameterDomain = parameterDomains[parameter] else { return nil }
        // shortcut: rank tuple-selected keys only for a singleton literal parameter; prove wider projections before accepting them.
        switch parameterDomain.computation.operation {
        case .setLiteral:
            guard parameterDomain.computation.children.count == 1 else { return nil }
        case .value(.set(let values)):
            guard values.count == 1 else { return nil }
        default: return nil
        }
        let parameterEvaluator = CompiledEvaluator(variableValues: [:], operators: operators)
        guard case .set(let allowedValues) = try? parameterEvaluator.evaluate(parameterDomain),
              let allowedValue = allowedValues.first, allowedValues.count == 1 else { return nil }
        let evaluator = CompiledEvaluator(variableValues: [:], operators: operators,
            bindings: CompiledBindings().binding(allowedValue, to: parameter))
        guard case .set(let members) = try? evaluator.evaluate(domain) else { return nil }
        guard !members.isEmpty, members.allSatisfy(choiceMemberHasExactIdentity) else { return nil }
        return members.sorted()
    }

    private func directParameterChoiceMembers(_ binder: BinderID) -> [CompiledValue]? {
        guard let parameterDomain = parameterDomains[binder] else { return nil }
        let allowedValues: [CompiledValue]
        switch parameterDomain.computation.operation {
        case .value(.set(let values)):
            allowedValues = Array(values)
        case .setLiteral:
            allowedValues = parameterDomain.computation.children.compactMap(closedChoiceMember)
            guard allowedValues.count == parameterDomain.computation.children.count else { return nil }
        default: return nil
        }
        var members: Set<CompiledValue> = []
        for allowedValue in allowedValues {
            guard case .set(let values) = allowedValue else { return nil }
            members.formUnion(values)
        }
        guard !members.isEmpty, members.allSatisfy(choiceMemberHasExactIdentity) else { return nil }
        return members.sorted()
    }

    private func closedChoiceMember(_ expression: CompiledExpression) -> CompiledValue? {
        let value = expression.computation
        switch value.operation {
        case .value(let value): return value
        case .setLiteral:
            let members = value.children.compactMap(closedChoiceMember)
            return members.count == value.children.count ? .set(Set(members)) : nil
        case .tupleLiteral:
            let members = value.children.compactMap(closedChoiceMember)
            return members.count == value.children.count ? .tuple(members) : nil
        default: return nil
        }
    }

    private func choiceMemberHasExactIdentity(_ value: CompiledValue) -> Bool {
        switch value {
        case .integer, .boolean, .constant: true
        case .string(let text): TLAValue.canonicalSwiftString(text) == .string(text)
        case .tuple(let members): members.allSatisfy(choiceMemberHasExactIdentity)
        default: false
        }
    }

    /// Serialize a bijective, independent record comprehension without materializing a UNION of sets.
    private func cartesianRecordFields(_ expression: CompiledExpression) -> [(name: String, domain: CompiledExpression)]? {
        var body = expression.computation
        var domains: [BinderID: CompiledExpression] = [:]
        while true {
            let flattened: Bool
            if case .unionAll = body.operation {
                body = body.children[0].computation
                flattened = true
            } else {
                flattened = false
            }
            guard case .setMap(let binder) = body.operation,
                  domains[binder] == nil else { return nil }
            domains[binder] = body.children[1]
            body = body.children[0].computation
            if !flattened { break }
        }
        guard case .recordLiteral(let names) = body.operation,
              names.count == domains.count, names.count == body.children.count,
              Set(names).count == names.count,
              TLAExpressionSource.supportsRecord(.set, names: names) else { return nil }
        var fields: [(name: String, domain: CompiledExpression)] = []
        var used: Set<BinderID> = []
        for (name, value) in zip(names, body.children) {
            guard case .boundValue(let binder) = value.computation.operation,
                  let domain = domains[binder], used.insert(binder).inserted else { return nil }
            fields.append((name, domain))
        }
        var pending = Array(domains.values)
        while let domain = pending.popLast() {
            switch domain.operation {
            case .boundValue(let binder):
                if used.contains(binder) { return nil }
            case .value, .stateVariable, .integerRange, .convert:
                break
            // Moving a fallible domain outside an empty outer iteration can introduce an error.
            // Other operations can also hide lexical captures outside their expression children.
            default: return nil
            }
            pending.append(contentsOf: domain.children)
        }
        return fields
    }

    private func formalParameter(_ parameter: CompiledFormalParameter) throws -> String {
        switch parameter {
        case .value(let binder, _): return try binderName(binder)
        case .operator(let operation, let arity):
            return "\(try operatorName(operation))(\(Array(repeating: "_", count: arity).joined(separator: ", ")))"
        }
    }

    func variableName(_ id: VariableID) throws -> String {
        guard layout.variables.indices.contains(id.ordinal) else { throw missing("variable", id.ordinal) }
        return layout.variables[id.ordinal].formalName
    }

    func actionReference(_ id: ActionID, named operatorName: String? = nil) throws -> String {
        try actionReferenceSource(id, named: operatorName).description
    }

    func actionReferenceSource(_ id: ActionID, named operatorName: String? = nil) throws -> TLAExpressionSource {
        guard layout.actions.indices.contains(id.ordinal),
              actions.indices.contains(id.ordinal) else { throw missing("action", id.ordinal) }
        let callee = TLAExpressionSource.reference(operatorName ?? layout.actions[id.ordinal].renderedName)
        let action = actions[id.ordinal]
        guard !action.bindings.isEmpty else { return callee }
        let parameters = try action.bindings.map { try binderName($0.binder) }
        let domains = try action.bindings.map { binding in
            try binding.literalMembers.map { try literalSource(.set(Set($0))) } ?? stateSource(binding.domain)
        }
        let bindings = Array(zip(parameters, domains))
        let application = try callee.applying(parameters.map(TLAExpressionSource.reference))
        if action.bindings.contains(where: { $0.literalMembers == nil }) {
            return try bindings.reversed().reduce(application) { result, binding in
                try result.quantified(.existential, name: binding.0, in: binding.1, spacedColon: false)
            }
        }
        return try application.quantified(.existential, bindings: bindings, spacedColon: false)
    }

    func binderName(_ id: BinderID) throws -> String {
        guard let name = bindings.binderName(binderSubstitution[id] ?? id) else { throw missing("binder", id.ordinal) }
        return name
    }

    func procedureName(_ id: ProcedureID) throws -> String {
        guard let procedure = layout.procedure(id) else { throw missing("procedure", id.ordinal) }
        return procedure.name
    }

    func controlLocationFormalName(_ id: ControlLocationID) throws -> String {
        guard let location = layout.controlLocation(id) else { throw missing("control location", id.ordinal) }
        return location.formalName
    }

    private func operatorName(_ id: OperatorID) throws -> String {
        guard let name = bindings.operatorName(id) else { throw missing("operator", id.ordinal) }
        return name
    }

    private func missing(_ kind: String, _ ordinal: Int) -> CompilationDiagnostic {
        .init(
            code: .unknownReference,
            stage: .rendering,
            path: "compiledRenderer.\(kind)[\(ordinal)]",
            expected: "a rendered declaration name",
            actual: "no declaration",
            nextSafeAction: "Compile the source model again before rendering."
        )
    }
}

/// Operand-delimited TLA+ syntax, independent of the expression representation.
extension CompiledOperation {
    /// Direct infix rendering after checked arithmetic and control have selected their lowering.
    var tlaInfixOperator: ExprSyntax.Operator? {
        switch self {
        case .add: .add
        case .subtract: .subtract
        case .multiply: .multiply
        case .modulo: .percent
        case .equal: .equal
        case .notEqual: .notEqual
        case .lessThan: .lessThan
        case .lessOrEqual: .lessThanOrEqual
        case .greaterThan: .greaterThan
        case .greaterOrEqual: .greaterThanOrEqual
        case .in: .member
        case .subset: .subsetOrEqual
        case .union: .union
        case .intersection: .intersection
        case .setDifference: .setDifference
        case .tupleConcatenate: .o
        case .integerRange: .range
        default: nil
        }
    }

    private var tlaOperandSyntax: (prefix: String, separator: String, suffix: String)? {
        if let op = tlaInfixOperator {
            return op == .range ? ("", op.rawValue, "") : ("(", " \(op.rawValue) ", ")")
        }
        if let name = tlaApplicationName { return (name + "(", ", ", ")") }
        return switch self {
        case .convert: ("(", "", ")")
        case .and: ("(IF ", " THEN ", " ELSE FALSE)")
        case .or: ("(IF ", " THEN TRUE ELSE ", ")")
        case .tupleDynamicAccess: ("", "[", "]")
        case .functionApply: ("", "[", "]")
        case .functionSet: ("[", " -> ", "]")
        case .negate: ("(-", "", ")")
        case .nextState: ("(", "", ")'")
        case .not: ("(~", "", ")")
        case .powerSet: ("SUBSET (", "", ")")
        case .unionAll: ("UNION ", "", "")
        case .domain: ("DOMAIN ", "", "")
        case .setLiteral: ("{", ", ", "}")
        case .tupleLiteral: ("<<", ", ", ">>")
        default: nil
        }
    }
}

/// A rendering instruction refers to an operand without owning another expression tree.
enum TLAExpressionPart: Equatable, Sendable {
    case text(String)
    case operand(Int)
}

extension CompiledOperation {
    func tlaSyntax(
        operandCount: Int,
        binderName: (BinderID) throws -> String,
        recordName: () -> String
    ) throws -> [TLAExpressionPart] {
        if let syntax = tlaOperandSyntax {
            var parts: [TLAExpressionPart] = [.text(syntax.prefix)]
            for index in 0..<operandCount {
                if index > 0 { parts.append(.text(syntax.separator)) }
                parts.append(.operand(index))
            }
            parts.append(.text(syntax.suffix))
            return parts
        }
        let parts: [TLAExpressionPart]
        switch self {
        case .stutteringStep:
            parts = [.text("(IF ("), .operand(0), .text(" = ("), .operand(0),
                .text(")') THEN TRUE ELSE "), .operand(1), .text(")")]
        case .ifThenElse:
            parts = [.text("(IF "), .operand(0), .text(" THEN "), .operand(1),
                .text(" ELSE "), .operand(2), .text(")")]
        case .tupleRemoving:
            parts = [.text("(SubSeq("), .operand(0), .text(", 1, ("), .operand(1),
                .text(" - 1)) \\o SubSeq("), .operand(0), .text(", ("), .operand(1),
                .text(" + 1), Len("), .operand(0), .text(")))")]
        case .tuplePrefix:
            parts = [.text("SubSeq("), .operand(0), .text(", 1, "), .operand(1), .text(")")]
        case .tupleReplacing:
            parts = [.text("["), .operand(0), .text(" EXCEPT !["), .operand(1), .text("] = "), .operand(2), .text("]")]
        case .tupleSwapping:
            // Both new values read the original sequence, so one EXCEPT exchanges the two elements.
            parts = [.text("["), .operand(0), .text(" EXCEPT !["), .operand(1), .text("] = "), .operand(0),
                .text("["), .operand(2), .text("], !["), .operand(2), .text("] = "), .operand(0),
                .text("["), .operand(1), .text("]]")]
        case .sequenceSelect(let binder):
            parts = [.text("SelectSeq("), .operand(0), .text(", LAMBDA \(try binderName(binder)): "),
                .operand(1), .text(")")]
        case .sequenceFromFunction:
            parts = [.operand(0)]
        case .setFilter(let binder):
            parts = [.text("{\(try binderName(binder)) \\in "), .operand(0), .text(" : "), .operand(1), .text("}")]
        case .setMap(let binder):
            parts = [.text("{"), .operand(0), .text(" : \(try binderName(binder)) \\in "), .operand(1), .text("}")]
        case .tupleAccess(let index):
            parts = [.operand(0), .text("[\(index)]")]
        case .recordLiteral(let fields):
            guard fields.count == operandCount else {
                throw CompiledValueType.diagnostic("rendering.record", "each record field requires one operand")
            }
            if !TLAExpressionSource.supportsRecord(.literal, names: fields) {
                let key = recordName()
                if fields.isEmpty { return [.text("[\(key) \\in {} |-> TRUE]")] }
                let values = recordName()
                let result = recordName()
                let domain = fields.map { TLAValue.string($0).description }.joined(separator: ", ")
                // Evaluate each operand once before field selection can make the function lazy.
                var record: [TLAExpressionPart] = [.text("(CHOOSE \(result) \\in {[\(key) \\in {\(domain)} |-> CASE ")]
                for (index, field) in fields.enumerated() {
                    if index > 0 { record.append(.text(" [] ")) }
                    record.append(.text("(\(key) = \(TLAValue.string(field))) -> \(values)[\(index + 1)]"))
                }
                record.append(.text("] : \(values) \\in {<<"))
                for index in fields.indices {
                    if index > 0 { record.append(.text(", ")) }
                    record.append(.operand(index))
                }
                record.append(.text(">>}} : TRUE)"))
                return record
            }
            var record: [TLAExpressionPart] = [.text("[")]
            for (index, field) in fields.enumerated() {
                if index > 0 { record.append(.text(", ")) }
                record += [.text("\(field) |-> "), .operand(index)]
            }
            record.append(.text("]"))
            parts = record
        case .recordAccess(let field):
            parts = [.text("("), .operand(0), .text(isTLARecordFieldName(field)
                ? ").\(field)" : ")[\(TLAValue.string(field))]")]
        case .functionLiteral(let binder):
            parts = [.text("[\(try binderName(binder)) \\in "), .operand(0), .text(" |-> "), .operand(1), .text("]")]
        case .except:
            parts = [.text("["), .operand(0), .text(" EXCEPT !["), .operand(1), .text("] = "), .operand(2), .text("]")]
        case .caseExpr(let hasOtherwise):
            let branchOperands = operandCount - (hasOtherwise ? 1 : 0)
            guard branchOperands >= 2, branchOperands.isMultiple(of: 2) else {
                throw CompiledValueType.diagnostic("rendering.case", "CASE requires condition/value pairs and an optional default")
            }
            // Overlapping TLA CASE arms do not guarantee the first matching value.
            var branches: [TLAExpressionPart] = []
            for index in stride(from: 0, to: branchOperands - 2, by: 2) {
                branches += [.text("(IF "), .operand(index), .text(" THEN "),
                    .operand(index + 1), .text(" ELSE ")]
            }
            branches += [.text("CASE "), .operand(branchOperands - 2), .text(" -> "), .operand(branchOperands - 1)]
            if hasOtherwise { branches += [.text(" [] OTHER -> "), .operand(branchOperands)] }
            if branchOperands > 2 { branches.append(.text(String(repeating: ")", count: branchOperands / 2 - 1))) }
            parts = branches
        case .forAll(let binder):
            parts = [.text("(\\A \(try binderName(binder)) \\in "), .operand(0), .text(" : "), .operand(1), .text(")")]
        case .exists(let binder):
            parts = [.text("(\\E \(try binderName(binder)) \\in "), .operand(0), .text(" : "), .operand(1), .text(")")]
        case .choose(let binder):
            parts = [.text("(CHOOSE \(try binderName(binder)) \\in "), .operand(0), .text(" : "), .operand(1), .text(")")]
        case .letValue(let binder, _):
            parts = [.text("(LET \(try binderName(binder)) == "), .operand(0), .text(" IN "), .operand(1), .text(")")]
        default:
            throw CompilationDiagnostic(code: .unknownReference, stage: .rendering,
                path: "compiledRenderer.operation", expected: "an operand syntax template",
                actual: String(describing: self), nextSafeAction: "Check operation lowering before rendering.")
        }
        return parts
    }
}

/// The level of a resolved function as SANY computes it: whether its definition reads a state variable, and which
/// of its parameters it reads in a position that counts. An argument whose parameter does not count leaves the
/// call's level unchanged, so `F(x)` is a constant when `F` ignores its parameter.
struct ResolvedFunctionLevel: Equatable, Sendable {
    var readsState = false
    var parameters: Set<Int> = []
}

extension CompiledTLARenderer {
    /// The level of every resolved function: the least fixpoint over the calls between them.
    func functionLevels() -> [ResolvedFunctionLevel] {
        var levels = Array(repeating: ResolvedFunctionLevel(), count: functions.count)
        var changed = true
        while changed {
            changed = false
            for (index, function) in functions.enumerated() {
                let parameters = Dictionary(uniqueKeysWithValues: function.parameters.enumerated().map { ($1.binder, $0) })
                let level = Self.level(of: [function.body] + (function.domainGuard.map { [$0] } ?? []),
                    parameters: parameters, functions: levels)
                if level != levels[index] {
                    levels[index] = level
                    changed = true
                }
            }
        }
        return levels
    }

    /// Whether the expression has a level above constant: it reads a state variable itself, or through a
    /// function that reads one or through an argument whose parameter counts.
    func readsState(_ expression: CompiledExpression, functionLevels: [ResolvedFunctionLevel]) -> Bool {
        Self.level(of: [expression], parameters: [:], functions: functionLevels).readsState
    }

    private static func level(
        of roots: [CompiledExpression], parameters: [BinderID: Int], functions: [ResolvedFunctionLevel]
    ) -> ResolvedFunctionLevel {
        var result = ResolvedFunctionLevel()
        var pending = roots
        while let expression = pending.popLast() {
            switch expression.operation {
            case .stateVariable:
                result.readsState = true
            case .boundValue(let binder):
                if let index = parameters[binder] { result.parameters.insert(index) }
            case .call(let id):
                let callee = functions[id.ordinal]
                if callee.readsState { result.readsState = true }
                for (index, argument) in expression.children.enumerated() where callee.parameters.contains(index) {
                    pending.append(argument)
                }
                continue
            default:
                break
            }
            pending += expression.children
        }
        return result
    }
}

extension CompiledExpression {
    /// Whether the expression holds a sequence fold, outside the bodies of the functions it calls.
    var containsFold: Bool {
        var pending = [self]
        while let expression = pending.popLast() {
            if case .foldFunction = expression.operation { return true }
            pending += expression.children
        }
        return false
    }
}
