import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum NestedConditionals {
    struct State {
        var depth: Int = 18
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope, depth: .oneOf(IntRange(0, through: 18)), value: .value(0))
            Algorithm("nested") {
                Do(Action.advance) {
                    If(state.depth >= 1) {
                        If(state.depth >= 2) {
                            If(state.depth >= 3) {
                                If(state.depth >= 4) {
                                    If(state.depth >= 5) {
                                        If(state.depth >= 6) {
                                            If(state.depth >= 7) {
                                                If(state.depth >= 8) {
                                                    If(state.depth >= 9) {
                                                        If(state.depth >= 10) {
                                                            If(state.depth >= 11) {
                                                                If(state.depth >= 12) {
                                                                    If(state.depth >= 13) {
                                                                        If(state.depth >= 14) {
                                                                            If(state.depth >= 15) {
                                                                                If(state.depth >= 16) {
                                                                                    If(state.depth >= 17) {
                                                                                        If(state.depth >= 18) {
                                                                                            state.value.set(42)
                                                                                        }
                                                                                    }
                                                                                }
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Stop()
                }
            }
        }
    }
}
