import SwiftTLA
import SwiftTLAMacros

/// Sixteen variables: thirteen with one initial value each and three chosen from a set, the last
/// one from a set that depends on the first. Each kind used to add a level of nesting to the
/// generated initial-state code.
@TLAModel(named: "ManyVariableInitialState")
struct ManyVariableInitialStateModel {
    var c0: Int
    var v0: Int = 0
    var v1: Int = 0
    var v2: Int = 0
    var v3: Int = 0
    var v4: Int = 0
    var v5: Int = 0
    var c1: Int
    var v6: Int = 0
    var v7: Int = 0
    var v8: Int = 0
    var v9: Int = 0
    var v10: Int = 0
    var v11: Int = 0
    var c2: Int
    var v12: Int = 0

    init() {
        c0 = anyOf(0...1)
        c1 = anyOf(0...1)
        c2 = anyOf(c0...1)
    }

    @Process("manyVariableInitialState", label: "ManyVariableInitialState")
    static func run() async throws {
        try await advance()
    }

    mutating func advance() throws {
        try require(v0 < 1)
        v0 += 1
    }
}
