import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct OwnedOutputBoundsTests {
    private func counts(_ source: String) throws -> (action: String, turn: String) {
        let file = Parser.parse(source: source)
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let methods = model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        func method(_ name: String) -> FunctionDeclSyntax? { methods.first { $0.name.text == name } }
        let start = try #require(method("start"))
        let count = OwnedSaidCount(members: [("a", "A", method("aSaid")), ("b", "B", method("bSaid"))], in: model)
        return (count.most(in: start), count.mostOfTurn(of: "a"))
    }

    @Test func silentCycleLeavesTheStepsOwnOutput() throws {
        let result = try counts("""
            struct Pair {
                mutating func start() { outputs.ready(); a.go() }
                mutating func aSaid(_ output: A.Output) { b.go() }
                mutating func bSaid(_ output: B.Output) { a.go() }
            }
            """)
        #expect(result.action == "1")
        #expect(result.turn == "0")
    }

    @Test func aCycleThatEmitsNeedsUnboundedRoomForEachIncomingOutput() throws {
        let result = try counts("""
            struct Pair {
                mutating func start() { a.go() }
                mutating func aSaid(_ output: A.Output) { sendAgain(); outputs.done() }
                mutating func sendAgain() { self.b.go() }
                mutating func bSaid(_ output: B.Output) { a.go() }
            }
            """)
        let again = #"SwiftTLA._saidTimes(SwiftTLA._ownedSaid(by: A.self, action: "go"), SwiftTLA._unboundedSaid)"#
        let cycle = "SwiftTLA._saidTimes(SwiftTLA._ownedSaid(by: B.self, action: \"go\"), \(again))"
        let handler = "SwiftTLA._saidSum(\(cycle), 1)"
        #expect(result.action == "SwiftTLA._saidTimes(SwiftTLA._ownedSaid(by: A.self, action: \"go\"), \(handler))")
        #expect(result.turn == "SwiftTLA._saidTimes(SwiftTLA._ownedTurnSaid(A.self, _turn), \(handler))")
    }

    @Test func aRequestThatYieldsNoImmediateOutputCanRestartTheSearch() throws {
        let result = try counts("""
            struct Search {
                mutating func start() { a.find() }
                mutating func aSaid(_ output: A.Output) {
                    if first { a.find() } else if second { finish() } else { a.find() }
                }
                mutating func finish() { outputs.done() }
            }
            """)
        let restart = #"SwiftTLA._saidTimes(SwiftTLA._ownedSaid(by: A.self, action: "find"), SwiftTLA._unboundedSaid)"#
        let handler = "SwiftTLA._saidLargest(\(restart), SwiftTLA._saidLargest(1, \(restart)))"
        #expect(result.turn == "SwiftTLA._saidTimes(SwiftTLA._ownedTurnSaid(A.self, _turn), \(handler))")
    }

    @Test func aLaterTurnFitsInAPartiallyOccupiedMailbox() throws {
        var driver = SearchDriver()
        let start = SearchDriver.Machine.Action.start
        #expect(SearchDriver._sends(start).sendsNothing)
        let started = driver._apply(start)
        #expect(started)
        var turns: [SearchDriver._Turn] = []
        driver._turns { turns.append($0) }
        let turn = try #require(turns.first { SearchDriver._sends($0)[0] > 0 })
        let sends = SearchDriver._sends(turn)[0]
        #expect(sends == 1)
        #expect(linkAdmits(before: 1, after: 1 + sends, capacity: 2))
        let restarted = driver._take(turn)
        #expect(restarted)
        #expect(driver._said.isEmpty)
        let finished = driver._take(turn)
        #expect(finished)
        #expect(driver._said.count == 1)
    }

    @Test func separateCallsOfTheSameHandlerBothCount() throws {
        let result = try counts("""
            struct Pair {
                mutating func start() { a.go(); a.go() }
                mutating func aSaid(_ output: A.Output) { outputs.done() }
            }
            """)
        #expect(result.action == #"SwiftTLA._saidSum(SwiftTLA._ownedSaid(by: A.self, action: "go"), SwiftTLA._ownedSaid(by: A.self, action: "go"))"#)
        #expect(result.turn == "SwiftTLA._ownedTurnSaid(A.self, _turn)")
    }
}
