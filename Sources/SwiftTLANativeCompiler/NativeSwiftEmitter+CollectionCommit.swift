import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLA

/// A collection value can stay in its original buffer if only its destination consumes it.
struct CollectionWrite {
    let target: VariableID
    let value: CompiledExpression
    let evaluation: Int
    let assignment: Int
    let unusedBindings: Set<BinderID>

    init?(_ steps: [CompactStep]) {
        var definitions: [BinderID: (Int, CompiledExpression)] = [:]
        var candidate: (slot: VariableID, value: CompiledExpression, site: Int, write: Int, binder: BinderID?)?
        for (index, step) in steps.enumerated() {
            switch step {
            case .predicate(let predicate, _) where predicate.authoredArmOffset == nil: break
            case .binding(let id, let rhs, _): definitions[id] = (index, rhs)
            case .write(let slot, let rhs, _):
                guard candidate == nil else { continue }
                var value = rhs, site = index
                var binding: BinderID?
                if case .boundValue(let id) = rhs.operation, let definition = definitions[id] {
                    (site, value) = definition
                    binding = id
                }
                guard let base = value.children.first, base.operation == .stateVariable(slot) else { continue }
                switch (value.operation, base.resultType) {
                case (.tupleAppend, .array), (.except, .dictionary(.int, .int)):
                    candidate = (slot, value, site, index, binding)
                default: continue
                }
            default: return nil
            }
        }
        guard let candidate else { return nil }
        var unused = Set(definitions.keys)
        var visited = Set<CompiledExpression>()
        // The in-place commit has no checking context. Keep contextual operations on the visitor.
        for (index, step) in steps.enumerated() where index != candidate.write || candidate.binder == nil {
            let expression: CompiledExpression
            switch step {
            case .write(_, let rhs, _), .binding(_, let rhs, _), .predicate(let rhs, _): expression = rhs
            default: return nil
            }
            var pending = [expression]
            while let node = pending.popLast() {
                guard visited.insert(node).inserted else { continue }
                switch node.operation {
                case .boundValue(let id):
                    if candidate.binder == id { return nil }
                    unused.remove(id)
                case .value, .stateVariable, .controlLocation, .convert,
                     .add, .subtract, .multiply, .divide, .integerDivide, .modulo, .negate,
                     .equal, .notEqual, .lessThan, .lessOrEqual, .greaterThan, .greaterOrEqual,
                     .and, .or, .not, .ifThenElse, .recordLiteral, .recordAccess, .except,
                     .functionApply, .tupleAppend, .tupleLength, .tupleHead: break
                default: return nil
                }
                pending.append(contentsOf: node.children)
            }
        }
        target = candidate.slot
        value = candidate.value
        evaluation = candidate.site
        assignment = candidate.write
        unusedBindings = unused
    }
}

extension NativeSwiftEmitter {
    mutating func collectionCommit(_ site: CollectionWrite, steps: [CompactStep], action: CompiledAction,
        configurationParameters: String) throws -> (DeclSyntax, NativeCollectionPreparation) {
        let check = ActionOperandCheck(program: program, stateFields: stateMemberNames, integerRepresentation: nativeIntegerRepresentation)
        let collection = site.target
        let append = site.value.operation == .tupleAppend
        let empty = append ? "[]" : "[:]"
        let mutation = append ? "_buffer.append(_element)" : "if _buffer[_key] != nil { _buffer[_key] = _element }"
        var expected: NativeCollectionPreparation = []
        var prefix: [String] = []
        var operands: [(name: String, type: String)] = []
        var values: [VariableID: String] = [:]
        func stage(_ name: String, _ node: CompiledExpression, _ operand: CompactOperand,
            path: String, keep: Bool = true) throws {
            let type = try swiftType(node.resultType)
            if keep { operands.append((name, type)) }
            var parser = Parser(type)
            let typeTokens = TypeSyntax.parse(from: &parser).tokens(viewMode: .sourceAccurate).map(\.text)
            expected.append((path, ["let", name, ":"] + typeTokens + ["="] + operand.tokens))
            prefix.append("let \(name): \(type) = \(operand.source)")
        }
        for (index, step) in steps.enumerated() {
            if index == site.evaluation {
                // EXCEPT evaluates its replacement before the key, even when the key is absent.
                let scope: [BinderID]
                switch step {
                case .binding(_, _, let bindings), .write(_, _, let bindings): scope = bindings
                default: throw unsupported("collection operand outside an assignment")
                }
                let element = site.value.children[append ? 1 : 2]
                try stage("_element", element, checkedCompactValue(element, scope: scope, check: check), path: step.operandPath)
                if !append {
                    let key = site.value.children[1]
                    try stage("_key", key, checkedCompactValue(key, scope: scope, check: check), path: step.operandPath)
                }
            } else if index != site.assignment {
                switch step {
                case .predicate(let predicate, let scope):
                    if predicate.booleanConstant != true {
                        let operand = try checkedCompactPredicate(predicate, scope: scope, check: check)
                        expected.append(("\(step.operandPath).\(index)", ["guard"] + operand.tokens + ["else", "{", "return", "nil", "}"]))
                        prefix.append("guard \(operand.source) else { return nil }")
                    }
                case .binding(let id, let rhs, let scope):
                    let name = binder(id)
                    try stage(name, rhs, checkedCompactValue(rhs, scope: scope, check: check), path: step.operandPath, keep: false)
                    if site.unusedBindings.contains(id) {
                        expected.append((step.operandPath, ["_", "=", name]))
                        prefix.append("_ = \(name)")
                    }
                case .write(let id, let rhs, let scope):
                    let name = "_staged\(id.ordinal)"
                    try stage(name, rhs, checkedCompactValue(rhs, target: id, scope: scope, check: check), path: step.operandPath)
                    values[id] = name
                default: throw unsupported("nonlinear collection commit")
                }
            }
        }
        let release = try executionState { $0 == collection ? empty : try stateValue($0) }
        let result = try executionState { $0 == collection ? "_buffer" : try (values[$0] ?? stateValue($0)) }
        func tuple(_ parts: [String]) -> String {
            parts.count == 1 ? parts[0] : "(" + parts.joined(separator: ", ") + ")"
        }
        let names = tuple(operands.map(\.name))
        let types = tuple(operands.map(\.type))
        let helper = DeclSyntax(stringLiteral: """
        private static func _commit\(action.id.ordinal)(_ state: inout Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
            func prepare(_ state: Snapshot) throws -> \(types)? {
                \(prefix.joined(separator: "\n"))
                return \(names)
            }
            func install(_ prepared: \(types), into state: inout Snapshot) {
                let \(names) = prepared
                var _buffer = \(try stateValue(collection))
                state = \(release)
                \(mutation)
                state = \(result)
            }
            guard let prepared = try prepare(state) else { return false }
            install(prepared, into: &state)
            return true
        }
        """)
        return (helper, expected)
    }
}
