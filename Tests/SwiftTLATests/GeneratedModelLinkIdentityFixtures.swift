import SwiftTLA
import SwiftTLAMacros

enum ValidationSliceFixture {
    @TLAModel
    enum Counter {
        struct State { var value: Int = 0 }
        enum Action: String, CaseIterable, Sendable { case advance }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, named: "SliceValidation") { state in
                Do(Action.advance, when: state.value == 0) { Assign(state.value, to: 1) }
                let bounded = Invariant { state.value <= 1 }
                bounded
                let safety = SwiftTLA.Validation {}.checking(only: [bounded])
                safety
            }
        }
    }
}

enum LongerValidationOwner {
    enum ValidationSliceFixture {
        @TLAModel
        enum Counter {
            struct State { var value: Int = 0 }
            enum Action: String, CaseIterable, Sendable { case advance }

            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, named: "SliceValidation") { state in
                    Do(Action.advance, when: state.value == 0) { Assign(state.value, to: 1) }
                    let bounded = Invariant { state.value <= 1 }
                    bounded
                    let safety = SwiftTLA.Validation {}.checking(only: [bounded])
                    safety
                }
            }
        }
    }
}
