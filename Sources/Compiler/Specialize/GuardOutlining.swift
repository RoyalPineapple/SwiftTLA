import SwiftTLA
/// Action-local guard definitions and their lexical parameters. Calls preserve execution at each site.
package struct GuardOutlining: Sendable {
    package struct Call: Equatable, Sendable {
        package let definition: Int
        package let arguments: [BinderID]
    }

    package struct Definition: Sendable {
        package let predicate: IRExpr
        package let parameters: [BinderID]
    }

    package private(set) var definitions: [Definition] = []
    package private(set) var calls: [IRExpr: Call] = [:]

    private(set) var choiceParameters: [BinderID: [BinderID]] = [:]

    init(_ action: CompiledAction, checkingRegisters: Bool) {
        enum Task {
            case visit(IRAction)
            case leaveScope
        }
        var work: [Task] = [.visit(action.body)]
        var scope = action.bindings.map(\.binder)
        var seenChoices: Set<BinderID> = []
        var uses: [(IRExpr, [Node], [BinderID])] = []
        var counts: [[Node]: Int] = [:]
        while let task = work.popLast() {
            guard case .visit(let node) = task else {
                scope.removeLast()
                continue
            }
            switch node {
            case .define(let definition, _, let body):
                scope.append(definition.binder)
                work.append(.leaveScope)
                work.append(.visit(body))
            case .existsAction(let id, _, let body):
                scope.append(id)
                // A binder duplicated by lowering cannot identify a unique failure projection.
                choiceParameters[id] = seenChoices.insert(id).inserted ? scope : nil
                work.append(.leaveScope)
                work.append(.visit(body))
            case .and(let lhs, let rhs), .or(let lhs, let rhs), .ifElse(_, let lhs, let rhs):
                work.append(.visit(rhs))
                work.append(.visit(lhs))
            case .guard_(let predicate):
                if checkingRegisters, let (key, arguments) = Self.signature(predicate, scope: scope) {
                    uses.append((predicate, key, arguments))
                    counts[key, default: 0] += 1
                }
            case .authoredTurn, .assign, .unchanged: break
            }
        }
        var indices: [[Node]: Int] = [:]
        for (predicate, key, arguments) in uses where counts[key, default: 0] > 1 {
            let index: Int
            if let existing = indices[key] {
                index = existing
            } else {
                index = definitions.count
                indices[key] = index
                definitions.append(.init(predicate: predicate, parameters: arguments))
            }
            calls[predicate] = Call(definition: index, arguments: arguments)
        }
    }

    private enum Operand: Hashable, Sendable {
        case exact(CompiledOperation), reference(Int)
        case recordField([UInt8]), recordFields([[UInt8]])
        case read(Int, CompiledValueType), exists(Int), forAll(Int), filter(Int), map(Int)
        case select(Int), function(Int), binding(Int, eager: Bool)
        case variant([CompiledVariantCase], [[CompiledVariantArm.Slot]])
    }
    private struct Node: Hashable, Sendable {
        let operation: Operand
        let type: CompiledValueType
        let arity: Int
    }

    private static func signature(_ predicate: IRExpr, scope: [BinderID]) -> ([Node], [BinderID])? {
        var pending = [predicate]
        var key: [Node] = []
        var positions: [IRExpr: Int] = [:]
        var aliases: [BinderID: Int] = [:]
        var captures: [BinderID] = []
        let incoming = Set(scope)
        var writesRegister = false
        func alias(_ id: BinderID) -> Int {
            if let prior = aliases[id] { return prior }
            let local = aliases.count
            aliases[id] = local
            if incoming.contains(id) { captures.append(id) }
            return local
        }
        while let node = pending.popLast() {
            if let position = positions[node] {
                key.append(Node(operation: .reference(position), type: node.resultType, arity: 0))
                continue
            }
            positions[node] = key.count
            let operation: Operand
            switch node.operation {
            case .recordAccess(let field): operation = .recordField(Array(field.utf8))
            case .recordLiteral(let fields): operation = .recordFields(fields.map { Array($0.utf8) })
            case .variantLiteral(let declared): operation = .recordFields(declared.recordFieldNames.map { Array($0.utf8) })
            case .setCheckingRegister:
                writesRegister = true
                operation = .exact(node.operation)
            case .boundValue(let id) where incoming.contains(id) || aliases[id] != nil:
                operation = .read(alias(id), node.resultType)
            case .exists(let id): operation = .exists(alias(id))
            case .forAll(let id): operation = .forAll(alias(id))
            case .setFilter(let id): operation = .filter(alias(id))
            case .setMap(let id): operation = .map(alias(id))
            case .sequenceSelect(let id): operation = .select(alias(id))
            case .functionLiteral(let id): operation = .function(alias(id))
            case .letValue(let id, let eager): operation = .binding(alias(id), eager: eager)
            // The operands have their own nodes, and an operation that holds them would compare their occurrences.
            case .variantSwitch(let selection):
                operation = .variant(selection.arms.map(\.declaration), selection.arms.map(\.slots))
            // Calls can read an enclosing lexical environment absent from their operand list.
            case .enabledAction, .call, .checkedCall, .operatorReference, .operatorApplication, .letIn,
                 .choose, .foldFunction: return nil
            default: operation = .exact(node.operation)
            }
            key.append(Node(operation: operation, type: node.resultType, arity: node.children.count))
            node.forEachStructuralOperand(reversed: true) { _, child in pending.append(child) }
        }
        guard writesRegister else { return nil }
        return (key, captures)
    }
}
