import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLAGateCore

/// The gate decides which of a model's methods a step runs as a statement.
struct StatementHelperTests {
    private static let source = """
        @TLAModel struct M {
            private(set) var x = 0
            private mutating func bump() { x += 1 }
            private func check() { assert(x >= 0) }
            private func apply(_ f: (Int) -> Int) {}
            private func escaping(_ f: @escaping (Int) -> Int) {}
            private func fails() throws {}
            private func value() -> Int { x }
            private func generic<T>(_ t: T) {}
            private static func make() {}
            @inline(__always) private func marked() {}
            private func declared()
        }
        """

    @Test("A private instance method with no result, async, typed throws, generics, attributes or function parameters runs as a statement")
    func oneRule() throws {
        let model = try #require(Parser.parse(source: Self.source).statements.first?.item.as(StructDeclSyntax.self))
        let expected: Set<String> = ["bump", "check", "fails"]
        #expect(Set(TurnSites.helpers(of: model).keys) == expected)
    }
}
