import SwiftTLA
import SwiftTLAMacros

/// Sixteen variables: thirteen with one initial value each and three chosen from a set, the last
/// one from a set that depends on the first. Each kind used to add a level of nesting to the
/// generated initial-state code.
@TLAName("ManyVariableInitialState") @TLAModel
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

    @TLAName("manyVariableInitialState") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() throws {
        try #when(v0 < 1)
        v0 += 1
    }
}

@TLAModel
struct ComputedChoiceStart {
    let unit: Int
    private(set) var chosen: Int
    private(set) var bound: Int
    private(set) var adjusted: Int
    private(set) var seed: Int
    private(set) var cost: Int
    private(set) var visits = 0

    init(unit: Int) {
        self.unit = unit
        seed = #anyOf([0, 5, 3])
        adjusted = seed + 1
        bound = adjusted / unit
        chosen = #anyOf(0..<bound)
        cost = 12 / bound
    }

    @Action mutating func visit() { visits += 1 }
}
