import SwiftTLA
import SwiftTLAMacros

let namedAction = NamedAction(name: "named", body: .unchanged(.named("floor")))
let namedActionBinding = namedAction.binding
let namedActionWithBinding = NamedAction(
    name: "namedWithBinding",
    body: .unchanged(.named("floor")),
    binding: ActionBinding(name: "id", values: [.int(1), .int(2)])
)

let singleParameter = #spec("InvalidSingleParameterActionAPI") {}
let multipleParameters = #spec("InvalidMultipleParameterActionAPI") {}
let idParameter = #spec("InvalidIDParameterActionAPI") {}
let namedParameters = #spec("InvalidNamedParameterActionAPI") {}
