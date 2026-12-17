import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

// Every model has two starts. The literal models cannot fail. In the dependent models each field after the
// first is a checked addition to the field before it, so a failure could observe every earlier field.

@TLAModel(.fixture)
enum OneFieldInitialization {
    @_FixtureState struct State {
        var f0: Int
    }

    enum Action: String, CaseIterable, Sendable { case stay }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OneFieldInitialization") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                f0: .oneOf(SetExpr<Int>.literal(0, 1)))
            Do(Action.stay) { Assign(state.f0, to: state.f0) }
        }
    }
}

@TLAModel(.fixture)
enum FourLiteralInitialization {
    @_FixtureState struct State {
        var f0: Int
        var f1: Int
        var f2: Int
        var f3: Int
    }

    enum Action: String, CaseIterable, Sendable { case stay }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FourLiteralInitialization") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                f0: .oneOf(SetExpr<Int>.literal(0, 1)),
                f1: .value(1),
                f2: .value(2),
                f3: .value(3))
            Do(Action.stay) { Assign(state.f0, to: state.f0) }
        }
    }
}

@TLAModel(.fixture)
enum FourDependentInitialization {
    @_FixtureState struct State {
        var f0: Int
        var f1: Int
        var f2: Int
        var f3: Int
    }

    enum Action: String, CaseIterable, Sendable { case stay }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FourDependentInitialization") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                f0: .oneOf(SetExpr<Int>.literal(0, 1)),
                f1: .value(State.initial(\.f0) + 1),
                f2: .value(State.initial(\.f1) + 1),
                f3: .value(State.initial(\.f2) + 1))
            Do(Action.stay) { Assign(state.f0, to: state.f0) }
        }
    }
}

@TLAModel(.fixture)
enum SixteenLiteralInitialization {
    @_FixtureState struct State {
        var f0: Int
        var f1: Int
        var f2: Int
        var f3: Int
        var f4: Int
        var f5: Int
        var f6: Int
        var f7: Int
        var f8: Int
        var f9: Int
        var f10: Int
        var f11: Int
        var f12: Int
        var f13: Int
        var f14: Int
        var f15: Int
    }

    enum Action: String, CaseIterable, Sendable { case stay }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SixteenLiteralInitialization") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                f0: .oneOf(SetExpr<Int>.literal(0, 1)),
                f1: .value(1),
                f2: .value(2),
                f3: .value(3),
                f4: .value(4),
                f5: .value(5),
                f6: .value(6),
                f7: .value(7),
                f8: .value(8),
                f9: .value(9),
                f10: .value(10),
                f11: .value(11),
                f12: .value(12),
                f13: .value(13),
                f14: .value(14),
                f15: .value(15))
            Do(Action.stay) { Assign(state.f0, to: state.f0) }
        }
    }
}

@TLAModel(.fixture)
enum SixteenDependentInitialization {
    @_FixtureState struct State {
        var f0: Int
        var f1: Int
        var f2: Int
        var f3: Int
        var f4: Int
        var f5: Int
        var f6: Int
        var f7: Int
        var f8: Int
        var f9: Int
        var f10: Int
        var f11: Int
        var f12: Int
        var f13: Int
        var f14: Int
        var f15: Int
    }

    enum Action: String, CaseIterable, Sendable { case stay }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SixteenDependentInitialization") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                f0: .oneOf(SetExpr<Int>.literal(0, 1)),
                f1: .value(State.initial(\.f0) + 1),
                f2: .value(State.initial(\.f1) + 1),
                f3: .value(State.initial(\.f2) + 1),
                f4: .value(State.initial(\.f3) + 1),
                f5: .value(State.initial(\.f4) + 1),
                f6: .value(State.initial(\.f5) + 1),
                f7: .value(State.initial(\.f6) + 1),
                f8: .value(State.initial(\.f7) + 1),
                f9: .value(State.initial(\.f8) + 1),
                f10: .value(State.initial(\.f9) + 1),
                f11: .value(State.initial(\.f10) + 1),
                f12: .value(State.initial(\.f11) + 1),
                f13: .value(State.initial(\.f12) + 1),
                f14: .value(State.initial(\.f13) + 1),
                f15: .value(State.initial(\.f14) + 1))
            Do(Action.stay) { Assign(state.f0, to: state.f0) }
        }
    }
}
