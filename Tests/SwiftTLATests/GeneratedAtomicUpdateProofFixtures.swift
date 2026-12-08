import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum GeneratedAtomicCopyProofModel {
    struct State {
        var first: Int = 0
        var second: Int = 1
    }

    enum Action: String, CaseIterable, Sendable {
        case copy
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedAtomicCopyProofModel") { state in
            let copy = Do(Action.copy) {
                Assign(state.first, to: state.second)
                Assign(state.second, to: state.first)
            }
            copy
        }
    }
}

@TLAModel
enum RenamedAtomicCopyProofModel {
    struct State {
        var left: Int = 0
        var right: Int = 1
    }

    enum Action: String, CaseIterable, Sendable {
        case copy
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RenamedAtomicCopyProofModel") { state in
            let copy = Do(Action.copy) {
                Assign(state.left, to: state.right)
                Assign(state.right, to: state.left)
            }
            copy
        }
    }
}

@TLAModel
enum GeneratedBooleanCaptureProofModel {
    struct State {
        var flag: Bool = false
        var mirror: Bool = true
    }

    enum Action: String, CaseIterable, Sendable {
        case copy
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedBooleanCaptureProofModel") { state in
            Do(Action.copy) {
                Let(state.mirror) { captured in
                    Assign(state.flag, to: captured)
                }
            }
        }
    }
}

@TLAModel
enum GeneratedBooleanEqualityProofModel {
    struct State {
        var flag: Bool = false
        var mirror: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case compare
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedBooleanEqualityProofModel") { state in
            Do(Action.compare) {
                Let(state.mirror == state.flag) { matches in
                    Assign(state.flag, to: matches)
                }
            }
        }
    }
}

@TLAModel
enum GeneratedCheckedEqualityProofModel {
    struct State {
        var left: Int
        var right: Int = 3
        var matched: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case compare
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedCheckedEqualityProofModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                left: .oneOf(SetExpr<Int>.literal(2, 9_223_372_036_854_775_807)))

            Do(Action.compare) {
                Let(state.left + 1 == state.right) { result in
                    Assign(state.matched, to: result)
                }
            }
        }
    }
}

@TLAModel
enum GeneratedPredicateCaptureProofModel {
    struct State {
        var left: Int = 2
        var right: Int = 3
        var matched: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case compare
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedPredicateCaptureProofModel") { state in
            Do(Action.compare) {
                Let(!(state.left < state.right)) { result in
                    Assign(state.matched, to: result)
                }
            }
        }
    }
}

@TLAModel
enum GeneratedScalarGuardProofModel {
    struct State {
        var left: Int
        var right: Int = 3
        var advanced: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedScalarGuardProofModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                left: .oneOf(SetExpr<Int>.literal(2, 4)))

            Do(Action.advance) {
                Guard(state.left < state.right)
                Assign(state.advanced, to: true)
            }
        }
    }
}

@TLAModel
enum GeneratedStringGuardProofModel {
    struct State {
        var left: FormalString
        var right: FormalString = "alpha"
        var advanced: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedStringGuardProofModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                left: .oneOf(SetExpr<FormalString>.literal("alpha", "beta")))

            Do(Action.advance) {
                Guard((state.left == state.right) && (state.left == "alpha") && (state.left != "beta"))
                Assign(state.advanced, to: true)
            }
        }
    }
}

@TLAModel
enum GeneratedMixedPrefixOverflowModel {
    struct State {
        var count: Int = 0
        var flag: Bool = false
        var limit: Int = 9_223_372_036_854_775_807
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedMixedPrefixOverflowModel") { state in
            Do(Action.choose) {
                If(state.count < state.limit) {
                    Assign(state.count, to: 7)
                    Assign(state.flag, to: true)
                    Assign(state.count, to: state.limit + 1)
                } else: {
                    Assign(state.flag, to: false)
                }
            }
            let validation = Validation(label: "Overflow") {}
            validation
        }
    }
}
