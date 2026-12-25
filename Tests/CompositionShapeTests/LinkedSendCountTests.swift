import SwiftParser
import SwiftSyntax
@testable import SwiftTLACompiler
import Testing

/// The most outputs a holder's step can make when its members' `@Outputs(of:)` methods call one another.
struct LinkedSendCountTests {
    /// The holder `Pair` with members `a` and `b`, whose output methods call each other's member.
    static func count(_ source: String) throws -> (LinkedSendCount, StructDeclSyntax) {
        let file = Parser.parse(source: source)
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        let methods = model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        func method(_ name: String) -> FunctionDeclSyntax? { methods.first { $0.name.text == name } }
        return (LinkedSendCount(links: [], owned: ["a": ("A", method("aSaid")), "b": ("B", method("bSaid"))], in: model), model)
    }

    static func step(_ model: StructDeclSyntax) throws -> FunctionDeclSyntax {
        try #require(model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.first { $0.name.text == "start" })
    }

    /// A loop of outputs that says nothing (WiredSystemFixtures' Pairing, RenamedSplit, QuietSplit) counts nothing.
    @Test func aLoopThatSaysNothingCountsNothing() throws {
        let (count, model) = try Self.count("""
            struct Pair {
                mutating func start() throws { try a.go() }
                mutating func aSaid(_ output: A.Output) throws { try b.go() }
                mutating func bSaid(_ output: B.Output) throws { try a.go() }
            }
            """)
        #expect(count.most(in: try Self.step(model)) == [.known(0)])
    }

    /// A loop of outputs that says something on a port has no fixed bound there.
    @Test func aLoopThatSaysSomethingIsUnbounded() throws {
        let (count, model) = try Self.count("""
            struct Pair {
                mutating func start() throws { try a.go() }
                mutating func aSaid(_ output: A.Output) throws { outputs.done(); try b.go() }
                mutating func bSaid(_ output: B.Output) throws { try a.go() }
            }
            """)
        #expect(count.most(in: try Self.step(model)) == [.unbounded])
    }

    /// Members whose outputs don't come back keep a number.
    @Test func outputsWithoutALoopKeepTheirCount() throws {
        let (count, model) = try Self.count("""
            struct Pair {
                mutating func start() throws { try a.go() }
                mutating func aSaid(_ output: A.Output) throws { outputs.done(); try b.go() }
                mutating func bSaid(_ output: B.Output) throws { outputs.done() }
            }
            """)
        #expect(count.most(in: try Self.step(model)) == [.expression("(A._swiftTLAMostOutputs_go * (1 + B._swiftTLAMostOutputs_go))")])
    }
}
