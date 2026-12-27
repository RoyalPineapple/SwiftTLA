@testable import SwiftTLACheckedModel
import Testing

struct MessageBudgetTests {
    private let at = SourceSpan(file: "Client.swift", utf8: 0..<1)

    private func send(_ role: String) throws -> Stmt {
        let inputs = ModelType.Enumeration(name: "Request", cases: [.init(name: "put", text: "put")])
        return .send(role, try .enumCase(inputs, 0, at: at), at)
    }

    private func action(_ body: [Stmt], result: Expr? = nil) -> Model.Action {
        .init(name: Name("submit"), parameters: [], fairness: .none, body: body, span: at, result: result)
    }

    @Test func alternateRoutesShareOneSlotButSequentialSendsAdd() throws {
        let first = try send("left"), second = try send("right")
        let either = Stmt.branch(.bool(true, at: at), then: [first], else: [second], at)
        let both = Stmt.branch(.bool(true, at: at), then: [first, first], else: [second], at)
        func count(_ body: [Stmt]) -> [String: Int] {
            action(body).mostMessages { _, _ in "inbox" }
        }
        #expect(count([either]) == ["inbox": 1])
        #expect(count([first, second]) == ["inbox": 2])
        #expect(count([both]) == ["inbox": 2])
        #expect(count([both, either]) == ["inbox": 3])
        #expect(Stmt.mostMessages(in: [either]) == [.requirement("left"): 1, .requirement("right"): 1])
    }

    @Test func aMissingBindingInEitherArmSurfacesAtTheSend() throws {
        struct Unbound: Error, Equatable { let span: SourceSpan }
        let branch = Stmt.branch(.bool(true, at: at), then: [try send("left")], else: [try send("missing")], at)
        let step = action([branch])
        #expect(throws: Unbound(span: at)) {
            try step.mostMessages { (target: MessageDestination, span: SourceSpan) throws(Unbound) -> String? in
                guard target == .requirement("left") else { throw Unbound(span: span) }
                return "inbox"
            }
        }
    }

    @Test func anOutputAndItsDirectedReplyShareTheOutbox() throws {
        let box = FieldID(3)
        let queue = Expr.field(box, .array(.int), at: at)
        let output = try Expr.apply(.arrayAppending, [queue, .int(7, at: at)], at: at)
        let body = [Stmt.branch(.bool(false, at: at), then: [.assign(box, output, at)], else: [], at)]
        let outbox = MessageDestination.queue(box, path: [])
        let returning = action(body, result: .int(5, at: at))
        let called = returning.mostMessages(replyTo: outbox) { destination, _ in destination }
        let synchronous = returning.mostMessages { destination, _ in destination }
        let oneWay = action(body).mostMessages(replyTo: outbox) { destination, _ in destination }
        #expect(called == [outbox: 2])
        #expect(synchronous == [outbox: 1])
        #expect(oneWay == [outbox: 1])
    }

    @Test func conditionalQueueWritesResolveAtTheRecordPathBeforeMerging() throws {
        let holder = FieldID(2)
        let state = ModelType.Record(name: "Ports", fields: [
            .init(name: "a", type: .array(.int)), .init(name: "b", type: .array(.int))
        ])
        let base = Expr.field(holder, .record(state), at: at)
        func append(_ index: Int) throws -> Expr {
            let queue = try Expr.recordField(base, index, at: at)
            let next = try Expr.apply(.arrayAppending, [queue, .int(1, at: at)], at: at)
            return try .recordWith(base, index, next, at: at)
        }
        let choice = try Expr.conditional(.bool(true, at: at), append(0), append(1), at: at)
        let body = [Stmt.assign(holder, choice, at), try send("alsoHere")]
        let physical = MessageDestination.queue(holder, path: [0])
        let counts = action(body).mostMessages { destination, _ in
            destination == .requirement("alsoHere") || destination == .queue(holder, path: [1]) ? physical : destination
        }
        #expect(counts == [physical: 2])
    }
}
