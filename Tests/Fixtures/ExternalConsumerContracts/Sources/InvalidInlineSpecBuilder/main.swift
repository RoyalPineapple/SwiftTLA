import SwiftTLA
import SwiftTLAMacros

enum Step: String, CaseIterable, Sendable { case advance }

let specification = #spec("Retired") {}
let algorithm = Algorithm("Retired") {}
let qualifiedAlgorithm = SwiftTLA.Algorithm("Retired") {}
let step = Do(Step.advance) {}
let qualifiedStep = SwiftTLA.Do(Step.advance) {}
typealias FormerBuilder = SwiftTLA.SpecBuilder
typealias FormerComponent = SwiftTLA.SpecComponent
typealias FormerVariable = SwiftTLA.VarDecl
typealias FormerAction = SwiftTLA.ActionDecl
typealias FormerView = SwiftTLA.StateView
typealias FormerFairnessCondition = SwiftTLA.FairnessCondition
typealias FormerSymmetrySetDecl = SwiftTLA.SymmetrySetDecl
typealias FormerRefinementDecl = SwiftTLA.RefinementDecl
typealias FormerImportDecl = SwiftTLA.ImportDecl
typealias FormerFormalModuleParameter = SwiftTLA.FormalModuleParameter
_ = (specification, algorithm, qualifiedAlgorithm, step, qualifiedStep)
