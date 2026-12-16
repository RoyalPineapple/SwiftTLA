import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

enum ValidationSliceFixture {
    @TLAModel(.fixture)
    enum Counter {
        @_FixtureState struct State { var value: Int = 0 }
        enum Action: String, CaseIterable, Sendable { case advance }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, named: "SliceValidation") { state in
                Do(Action.advance, when: state.value == 0) { Assign(state.value, to: 1) }
                let bounded = Invariant { state.value <= 1 }
                Validation("safety") {}.checking(only: [bounded])
            }
        }
    }
}

enum LongerValidationOwner {
    enum ValidationSliceFixture {
        @TLAModel(.fixture)
        enum Counter {
            @_FixtureState struct State { var value: Int = 0 }
            enum Action: String, CaseIterable, Sendable { case advance }

            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, named: "SliceValidation") { state in
                    Do(Action.advance, when: state.value == 0) { Assign(state.value, to: 1) }
                    let bounded = Invariant { state.value <= 1 }
                    Validation("safety") {}.checking(only: [bounded])
                }
            }
        }
    }
}
