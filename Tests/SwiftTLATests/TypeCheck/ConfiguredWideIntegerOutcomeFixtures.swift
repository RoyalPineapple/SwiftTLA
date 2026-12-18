import SwiftTLA
import SwiftTLAMacros

/// One step writes values beyond 32 bits: `small` passes 2^31 and `maximum` reaches `Int.max` without overflowing.
@TLAModel(refinementTarget: true, named: "ConfiguredWideIntegerSuccess")
struct ConfiguredWideIntegerSuccessModel {
    private(set) var small: Int = 0
    private(set) var maximum: Int = 0
    private(set) var committed: Bool = false

    // Each field is written twice; the second write reads the first, as in the order the statements are written.
    @Action("add") mutating func add() {
        small = 2_147_483_647
        small += 1
        maximum = 9_223_372_036_854_775_807
        maximum += 0
        committed = true
    }

    @Invariant("CommittedValues") var committedValues: Bool {
        !committed || (small == 2_147_483_648 && maximum == 9_223_372_036_854_775_807)
    }

    /// `wideSend` checks only the public send of `add`.
    static func scenarios() throws -> [Machine.ValidationScenario] {
        let add = Machine.Expect(sending: .add, from: .init(small: 0, maximum: 0, committed: false),
            toProduce: .init(small: 2_147_483_648, maximum: Int.max, committed: true))
        return [.run("wideSend", checking: [], expectations: [add])]
    }
}

/// Refines `ConfiguredWideIntegerSuccessModel`. `choose` overflows from its start (`limit + 1` with `limit` at
/// `Int.max`), so the tests only compile and export this model; they never run it.
@TLAModel
struct ConfiguredWideIntegerRefinementSource {
    private(set) var count: Int = 0
    private(set) var flag: Bool = false
    private(set) var limit: Int = 9_223_372_036_854_775_807

    @Action("choose") mutating func choose() {
        if count < limit {
            count = 7
            flag = true
            count = limit + 1
        } else {
            flag = false
        }
    }

    @Refinement("Projected") var projected: ConfiguredWideIntegerSuccessModel.State {
        .init(small: 0, maximum: limit, committed: flag)
    }
}

/// Configured integer inputs, one of them `Int.max`, bound by the `Boundary` scenario.
@TLAModel(named: "ConfiguredWideIntegerParameter")
struct ConfiguredWideIntegerParameterModel {
    @TLADomain(IntRange(1, through: 2)) package let increment: Int
    @TLADomain(Set<Int>([9_223_372_036_854_775_807])) package let ceiling: Int

    private(set) var value: Int = 2_147_483_647

    @Action("add") mutating func add() throws {
        try require(value == 2_147_483_647)
        value += increment
    }

    @Invariant("UnderCeiling") var underCeiling: Bool { value <= ceiling }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [.run("Boundary", configuration: try .init(increment: 2, ceiling: Int.max), checking: Set(Machine.Property.allCases))]
    }
}

/// `copy` writes one conditional value to two fields. Its `start + 1` appears twice in the unarmed arm; once armed,
/// the selected arm `limit + 2` overflows, so the tests never send `copy` after `arm`.
@TLAModel(named: "ConditionalArithmetic")
struct ConditionalArithmeticModel {
    private(set) var start: Int = 1
    private(set) var limit: Int = 9_223_372_036_854_775_807
    private(set) var armed: Bool = false
    private(set) var first: Int = 0
    private(set) var second: Int = 0

    @Action("copy") mutating func copy() {
        first = armed ? limit + 2 : (limit < start + 1 ? limit : start + 1)
        second = armed ? limit + 2 : (limit < start + 1 ? limit : start + 1)
    }

    @Action("arm") mutating func arm() {
        armed = true
    }
}
