import SwiftTLA
import SwiftTLAMacros

/// Sixteen variables: thirteen with one initial value each and three chosen from a set, the last
/// one from a set that depends on the first. Each kind used to add a level of nesting to the
/// generated initial-state code.
@TLAModel(named: "ManyVariableInitialState")
struct ManyVariableInitialStateModel {
    private(set) var c0: Int
    private(set) var v0: Int = 0
    private(set) var v1: Int = 0
    private(set) var v2: Int = 0
    private(set) var v3: Int = 0
    private(set) var v4: Int = 0
    private(set) var v5: Int = 0
    private(set) var c1: Int
    private(set) var v6: Int = 0
    private(set) var v7: Int = 0
    private(set) var v8: Int = 0
    private(set) var v9: Int = 0
    private(set) var v10: Int = 0
    private(set) var v11: Int = 0
    private(set) var c2: Int
    private(set) var v12: Int = 0

    init() {
        c0 = #anyOf(0...1)
        c1 = #anyOf(0...1)
        c2 = #anyOf(c0...1)
    }

    @Process("manyVariableInitialState", label: "ManyVariableInitialState")
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() throws {
        try #when(v0 < 1)
        v0 += 1
    }
}
