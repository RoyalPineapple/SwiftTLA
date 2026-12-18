import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

@Suite("PlusCal multi-binding Choose")
struct MultiBindingChooseTests {
    @Test("two choices in one turn lower to nested existential choices")
    func nestsTwoChoices() throws {
        let model = try compiledFixture(MultiBindingChooseModel.self, in: "MultiBindingChooseTests.swift")
        #expect(try model.render().tlaBundle.tla.contains("\\E"))
    }
}

/// One turn picks a value from each of two ordered ranges and stores both in `selected`.
@TLAModel(named: "MultiBindingChoose")
struct MultiBindingChooseModel {
    private(set) var selected: Int = 0

    @Process("multiBindingChoose", label: "MultiBindingChoose")
    private static func run() async throws {
        try await choose()
    }

    @Step private mutating func choose() throws {
        let first = try #oneOf(1...2)
        let second = try #oneOf(10...11)
        selected = first * 100 + second
    }
}
