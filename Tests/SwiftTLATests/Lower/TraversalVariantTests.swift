@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct TraversalVariantTests {
    private enum Event: Equatable {
        case node(String, scope: [Int])
        case operand(Int, scope: [Int])
    }

    private enum Failure: Error, Equatable {
        case observer(Int)
        case operand(Int)
    }

    private struct Outcome {
        var events: [Event] = []
        var failure: Failure?
        var result: [String]?
    }

    @Test("Every traversal visits a nested binder, CASE and sequence in source order with the same scopes",
          arguments: TraversalVariant.allCases, [IRStructuralMode.read, .rewrite])
    func visitsInOrder(variant: TraversalVariant, mode: IRStructuralMode) throws {
        let outcome = try run(variant, .shallow, mode)
        #expect(outcome.events == [
            .node("binding", scope: []), .operand(1, scope: []),
            .node("selection", scope: [7]),
            .node("operand", scope: [7]), .operand(2, scope: [7]),
            .node("add", scope: [7]),
            .node("operand", scope: [7]), .operand(3, scope: [7]),
            .node("operand", scope: [7]), .operand(4, scope: [7]),
            .node("operand", scope: [7]), .operand(5, scope: [7]),
            .node("binding", scope: [7]), .operand(6, scope: [7]),
            .node("operand", scope: [8, 7]), .operand(7, scope: [8, 7]),
            .node("sequence", scope: [7]),
            .node("operand", scope: [7]), .operand(8, scope: [7]),
            .node("selection", scope: [7]),
            .node("operand", scope: [7]), .operand(9, scope: [7]),
            .node("operand", scope: [7]), .operand(10, scope: [7])
        ])
    }

    @Test("The traversals agree on visits, scopes and the resulting tree",
          arguments: TraversalShape.allCases, [IRStructuralMode.read, .rewrite])
    func traversalsAgree(shape: TraversalShape, mode: IRStructuralMode) throws {
        let reference = try run(.currentDriver, shape, mode)
        let expected = text(shape.term(offset: mode == .read ? 0 : 100))
        for variant in TraversalVariant.allCases {
            let outcome = try run(variant, shape, mode)
            #expect(outcome.events == reference.events, "\(variant)")
            #expect(outcome.result == expected, "\(variant)")
        }
    }

    @Test("An observer or operand error stops every traversal at the same visit",
          arguments: TraversalShape.allCases, [IRStructuralMode.read, .rewrite])
    func errorsStopAtTheSameVisit(shape: TraversalShape, mode: IRStructuralMode) throws {
        for failure in [Failure.observer(1), .observer(9), .operand(1), .operand(4)] {
            let reference = try run(.currentDriver, shape, mode, failingAt: failure)
            for variant in TraversalVariant.allCases {
                let outcome = try run(variant, shape, mode, failingAt: failure)
                #expect(outcome.failure == failure, "\(variant)")
                #expect(outcome.result == nil, "\(variant)")
                #expect(outcome.events == reference.events, "\(variant)")
            }
        }
    }

    /// A failure names the one-based observer or operand call that throws. The throwing call is recorded first.
    private func run(
        _ variant: TraversalVariant, _ shape: TraversalShape, _ mode: IRStructuralMode, failingAt failure: Failure? = nil
    ) throws -> Outcome {
        var outcome = Outcome()
        var observed = 0
        var operands = 0
        let visitor = TraversalVisitor(observe: { term, scope in
            observed += 1
            outcome.events.append(.node(name(term), scope: ordinals(scope)))
            if failure == .observer(observed) { throw Failure.observer(observed) }
        }, operand: { value, scope in
            operands += 1
            outcome.events.append(.operand(value, scope: ordinals(scope)))
            if failure == .operand(operands) { throw Failure.operand(operands) }
            return value + 100
        })
        do {
            let result = try variant.traverse(shape.term(), mode: mode, visitor: visitor)
            outcome.result = text(result)
        } catch let thrown as Failure {
            outcome.failure = thrown
        }
        return outcome
    }

    /// Innermost binder first.
    private func ordinals(_ scope: IRStructuralScope) -> [Int] {
        var ordinals: [Int] = []
        var bindings = scope.bindings
        while case .binding(let binder, let outer) = bindings {
            ordinals.append(binder.ordinal)
            bindings = outer
        }
        return ordinals
    }

    private func name(_ term: TraversalTerm) -> String {
        switch term {
        case .operand: "operand"
        case .add: "add"
        case .binding: "binding"
        case .selection: "selection"
        case .sequence: "sequence"
        }
    }

    /// Preorder tokens with child counts, so two trees with equal tokens are equal. It does not recurse.
    private func text(_ root: TraversalTerm) -> [String] {
        var tokens: [String] = []
        var pending = [root]
        while let term = pending.popLast() {
            switch term {
            case .operand(let value): tokens.append("\(value)")
            case .add(let left, let right):
                tokens.append("add")
                pending += [right, left]
            case .binding(let binder, let value, let body):
                tokens.append("binding \(binder.ordinal) \(value)")
                pending.append(body)
            case .selection(let arms, let otherwise):
                tokens.append("selection \(arms.count) \(otherwise != nil)")
                if let otherwise { pending.append(otherwise) }
                for arm in arms.reversed() { pending += [arm.value, arm.condition] }
            case .sequence(let elements):
                tokens.append("sequence \(elements.count)")
                pending += elements.reversed()
            }
        }
        return tokens
    }
}
