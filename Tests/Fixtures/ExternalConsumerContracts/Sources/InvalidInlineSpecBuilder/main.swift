import SwiftTLA
import SwiftTLAMacros

enum Step: String, CaseIterable, Sendable { case advance }

let specification = #spec("Retired") {}
let algorithm = Algorithm("Retired") {}
let qualifiedAlgorithm = SwiftTLA.Algorithm("Retired") {}
let step = Do(Step.advance) {}
let qualifiedStep = SwiftTLA.Do(Step.advance) {}
_ = (specification, algorithm, qualifiedAlgorithm, step, qualifiedStep)
