@testable import SwiftTLA
@testable import SwiftTLACompiler

/// A small tree with the child layouts that the compiler's actions and expressions use.
indirect enum TraversalTerm {
    struct Arm {
        let condition: TraversalTerm
        let value: TraversalTerm
    }

    case operand(Int)
    case add(Self, Self)
    /// The operand belongs to the outer scope. Only the body can read the binder.
    case binding(BinderID, Int, body: Self)
    case selection([Arm], otherwise: Self?)
    case sequence([Self])
}

struct TraversalVisitor {
    let observe: (TraversalTerm, IRStructuralScope) throws -> Void
    let operand: (Int, IRStructuralScope) throws -> Int
}

/// Three ways to write the same traversal. Each observes a node, then its operand, then its children in order.
enum TraversalVariant: CaseIterable {
    case currentDriver
    case directIteration
    case sharedDescription

    func traverse(_ root: TraversalTerm, mode: IRStructuralMode, visitor: TraversalVisitor) throws -> TraversalTerm {
        switch self {
        case .currentDriver:
            // Node handling stays outside this closure, as it does for the compiler's actions.
            return try IRStructuralChildren<TraversalTerm>.walk([root], scope: .init(), mode: mode) {
                try $0.structuralChildren(scope: $1, visitor: visitor)
            }[0]
        case .directIteration:
            switch mode {
            case .read:
                try root.readDirectly(visitor: visitor)
                return root
            case .rewrite: return try root.rewriteDirectly(visitor: visitor)
            }
        case .sharedDescription: return try root.traverseDescription(mode: mode, visitor: visitor)
        }
    }
}

// MARK: - Current driver

private extension TraversalTerm {
    func structuralChildren(
        scope: IRStructuralScope, visitor: TraversalVisitor
    ) throws -> IRStructuralChildren<TraversalTerm> {
        try visitor.observe(self, scope)
        switch self {
        case .operand(let value):
            let updated = try visitor.operand(value, scope)
            return .leaf { .operand(updated) }
        case .add(let left, let right):
            return .branch([left, right], scope) { .add($0[0], $0[1]) }
        case .binding(let binder, let value, let body):
            let updated = try visitor.operand(value, scope)
            return .branch([body], scope.binding(binder)) { .binding(binder, updated, body: $0[0]) }
        case .selection(let arms, let otherwise):
            var children = arms.flatMap { [$0.condition, $0.value] }
            if let otherwise { children.append(otherwise) }
            let hasOtherwise = otherwise != nil
            return .branch(children, scope) {
                .selection(Self.arms(count: arms.count, in: $0), otherwise: hasOtherwise ? $0.last : nil)
            }
        case .sequence(let elements):
            return .branch(elements, scope) { .sequence($0) }
        }
    }

    static func arms(count: Int, in children: [Self]) -> [Arm] {
        (0..<count).map { .init(condition: children[$0 * 2], value: children[$0 * 2 + 1]) }
    }
}

// MARK: - Direct iteration

private extension TraversalTerm {
    enum RewriteWork {
        case visit(TraversalTerm, IRStructuralScope)
        case add
        case binding(BinderID, Int)
        case selection(armCount: Int, hasOtherwise: Bool)
        case sequence(Int)
    }

    func readDirectly(visitor: TraversalVisitor) throws {
        var pending: [(term: Self, scope: IRStructuralScope)] = [(self, .init())]
        while let (term, scope) = pending.popLast() {
            try visitor.observe(term, scope)
            switch term {
            case .operand(let value): _ = try visitor.operand(value, scope)
            case .add(let left, let right):
                pending.append((right, scope))
                pending.append((left, scope))
            case .binding(let binder, let value, let body):
                _ = try visitor.operand(value, scope)
                pending.append((body, scope.binding(binder)))
            case .selection(let arms, let otherwise):
                if let otherwise { pending.append((otherwise, scope)) }
                for arm in arms.reversed() {
                    pending.append((arm.value, scope))
                    pending.append((arm.condition, scope))
                }
            case .sequence(let elements):
                for element in elements.reversed() { pending.append((element, scope)) }
            }
        }
    }

    func rewriteDirectly(visitor: TraversalVisitor) throws -> Self {
        var pending: [RewriteWork] = [.visit(self, .init())]
        var results: [Self] = []
        while let work = pending.popLast() {
            switch work {
            case .visit(let term, let scope):
                try visitor.observe(term, scope)
                try term.schedule(in: scope, visitor: visitor, on: &pending, results: &results)
            case .add:
                let right = results.removeLast()
                let left = results.removeLast()
                results.append(.add(left, right))
            case .binding(let binder, let value):
                results.append(.binding(binder, value, body: results.removeLast()))
            case .selection(let armCount, let hasOtherwise):
                let otherwise = hasOtherwise ? results.removeLast() : nil
                let arms = Self.arms(count: armCount, in: Array(results.suffix(armCount * 2)))
                results.removeLast(armCount * 2)
                results.append(.selection(arms, otherwise: otherwise))
            case .sequence(let count):
                let elements = Array(results.suffix(count))
                results.removeLast(count)
                results.append(.sequence(elements))
            }
        }
        return results[0]
    }

    func schedule(
        in scope: IRStructuralScope, visitor: TraversalVisitor,
        on pending: inout [RewriteWork], results: inout [Self]
    ) throws {
        switch self {
        case .operand(let value): results.append(.operand(try visitor.operand(value, scope)))
        case .add(let left, let right):
            pending.append(.add)
            pending.append(.visit(right, scope))
            pending.append(.visit(left, scope))
        case .binding(let binder, let value, let body):
            pending.append(.binding(binder, try visitor.operand(value, scope)))
            pending.append(.visit(body, scope.binding(binder)))
        case .selection(let arms, let otherwise):
            pending.append(.selection(armCount: arms.count, hasOtherwise: otherwise != nil))
            if let otherwise { pending.append(.visit(otherwise, scope)) }
            for arm in arms.reversed() {
                pending.append(.visit(arm.value, scope))
                pending.append(.visit(arm.condition, scope))
            }
        case .sequence(let elements):
            pending.append(.sequence(elements.count))
            for element in elements.reversed() { pending.append(.visit(element, scope)) }
        }
    }
}

// MARK: - Shared description

/// Everything a traversal needs to know about one node. The description calls no visitor and has no mode.
private struct TraversalDescription {
    enum Role {
        case left, right, body, condition, value, otherwise, element
        var readsBinder: Bool { self == .body }
    }

    struct Child {
        let role: Role
        let term: TraversalTerm
    }

    var binder: BinderID?
    var operand: Int?
    var children: [Child] = []
    let build: (_ operand: Int?, _ children: [TraversalTerm]) -> TraversalTerm
}

private extension TraversalTerm {
    enum DescribedWork {
        case visit(TraversalTerm, IRStructuralScope)
        case build(TraversalDescription, operand: Int?)
    }

    var traversalDescription: TraversalDescription {
        switch self {
        case .operand(let value):
            return .init(operand: value) { operand, _ in .operand(operand ?? value) }
        case .add(let left, let right):
            return .init(children: [.init(role: .left, term: left), .init(role: .right, term: right)]) { _, children in
                .add(children[0], children[1])
            }
        case .binding(let binder, let value, let body):
            return .init(binder: binder, operand: value, children: [.init(role: .body, term: body)]) { operand, children in
                .binding(binder, operand ?? value, body: children[0])
            }
        case .selection(let arms, let otherwise):
            var operands: [TraversalDescription.Child] = []
            for arm in arms {
                operands.append(.init(role: .condition, term: arm.condition))
                operands.append(.init(role: .value, term: arm.value))
            }
            if let otherwise { operands.append(.init(role: .otherwise, term: otherwise)) }
            let hasOtherwise = otherwise != nil
            return .init(children: operands) { _, children in
                .selection(Self.arms(count: arms.count, in: children), otherwise: hasOtherwise ? children.last : nil)
            }
        case .sequence(let elements):
            return .init(children: elements.map { .init(role: .element, term: $0) }) { _, children in .sequence(children) }
        }
    }

    func traverseDescription(mode: IRStructuralMode, visitor: TraversalVisitor) throws -> Self {
        var pending: [DescribedWork] = [.visit(self, .init())]
        var results: [Self] = []
        while let work = pending.popLast() {
            switch work {
            case .visit(let term, let scope):
                try visitor.observe(term, scope)
                let description = term.traversalDescription
                let operand = try description.operand.map { try visitor.operand($0, scope) }
                let inner = description.binder.map { scope.binding($0) } ?? scope
                if mode == .rewrite { pending.append(.build(description, operand: operand)) }
                for child in description.children.reversed() {
                    pending.append(.visit(child.term, child.role.readsBinder ? inner : scope))
                }
            case .build(let description, let operand):
                let count = description.children.count
                let children = Array(results.suffix(count))
                results.removeLast(count)
                results.append(description.build(operand, children))
            }
        }
        return mode == .read ? self : results[0]
    }
}

// MARK: - Shapes

enum TraversalShape: CaseIterable {
    case shallow, wide, deep

    /// `offset` is added to every operand, so a rewritten tree has an expected value built without a traversal.
    func term(offset: Int = 0) -> TraversalTerm {
        func leaf(_ value: Int) -> TraversalTerm { .operand(value + offset) }
        switch self {
        case .shallow:
            return .binding(.init(ordinal: 7), 1 + offset, body: .selection([
                .init(condition: leaf(2), value: .add(leaf(3), leaf(4))),
                .init(condition: leaf(5), value: .binding(.init(ordinal: 8), 6 + offset, body: leaf(7)))
            ], otherwise: .sequence([leaf(8), .selection([.init(condition: leaf(9), value: leaf(10))], otherwise: nil)])))
        case .wide:
            return .sequence((0..<1_024).map { .add(leaf($0), leaf(-$0)) })
        case .deep:
            return (0..<1_024).reduce(leaf(0)) { term, level in
                switch level % 4 {
                case 0: .add(term, leaf(level))
                case 1: .binding(.init(ordinal: level), level + offset, body: term)
                case 2: .selection([.init(condition: leaf(level), value: term)], otherwise: leaf(-level))
                default: .sequence([leaf(level), term])
                }
            }
        }
    }
}
