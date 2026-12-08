import SwiftTLA
import SwiftTLAMacros

/// Exercises string serialization through the same complete-graph comparison as corpus models.
@TLAModel
package enum StringLiteralModel {
    package struct State {
        package var text: FormalString = "plain"
    }

    package enum Action: String, CaseIterable, Sendable {
        case Escape
        case Reset
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "StringLiterals") { state in
            SwiftTLA.Action("Escape") {
                state.text.becomes("quote\" slash\\ newline\n return\r tab\t form\u{c} e\u{301}")
                    .when(state.text == "plain")
            }
            SwiftTLA.Action("Reset") {
                state.text.becomes("plain").when(state.text != "plain")
            }
            Invariant("KnownText") {
                state.text == "plain" || state.text == "quote\" slash\\ newline\n return\r tab\t form\u{c} e\u{301}"
            }
            let StringLiterals = Validation {}
            StringLiterals
        }
    }
}
