import Foundation
import Crypto

/// A blocking, inspection-ready compiler failure.
public struct CompilationDiagnostic: Error, Sendable, Hashable, CustomStringConvertible {
    public enum Stage: String, Sendable, Hashable {
        case validation
        case lowering
        case binding
        case runtime
        case checking
        case rendering
        case linking
    }

    public enum Code: String, Sendable, Hashable {
        case invalidTypedRecordField
        case invalidTypedFunctionLiteral
        case invalidSequenceLength
        case invalidFiniteDomain
        case invalidFiniteDomainValue
        case invalidActionBinding
        case invalidAlgorithm
        case invalidAlgorithmFairnessPlacement
        case invalidAlgorithmAssumptionPlacement
        case invalidFormalDeclaration
        case invalidFormalOperatorApplication
        case missingVariableInitializer
        case invalidClosedValue
        case actionEnablednessInInitializer
        case cyclicActionEnabledness
        case cyclicVariableInitialization
        case stateDependentAssumption
        case emptySpecificationName
        case invalidSpecificationName
        case duplicateVariable
        case duplicateAction
        case duplicateInvariant
        case duplicateAlgorithm
        case invalidAuthoredPlusCalPlan
        case invalidSymmetryDeclaration
        case unsupportedSymmetryReduction
        case unsupportedFairnessProfile
        case duplicateRecordField
        case compilationIdentityMismatch
        case unsupportedGeneratedValueShape
        case unsupportedTypeParameterOperation
        case orderDependentTypeParameterUse
        case unsupportedCanonicalCandidateOrder
        /// A model spells one collection type two ways (a Swift `Set`/`Dictionary` and a `FormalSet`/`FormalDictionary`).
        case mixedCollectionSpelling
        /// A type that writes its own `==` or `hash(into:)` is used in model state.
        case customEqualityInModelState
        /// The generated machine cannot step the model by calling the author's own methods.
        case unsupportedAuthoredStep
        case unresolvedGeneratedValueShape
        case emptyFormalModuleClosure
        case cyclicFormalModule
        case conflictingFormalModuleSource
        case duplicateFormalModuleImport
        case invalidFormalModuleInstanceNamespace
        case duplicateFormalModuleInstanceNamespace
        case missingFormalModuleConfigurationTarget
        case duplicateFormalModuleConfiguration
        case duplicateFormalModuleReplacement
        case stateDependentFormalModuleReplacement
        case invalidFormalModuleArgument
        case duplicateFormalModuleArgument
        case duplicateFormalModuleSymbol
        case invalidRefinementName
        case duplicateRefinement
        case unresolvedRefinementInstance
        case unresolvedRefinementTarget
        case duplicateRefinementMapping
        case incompleteRefinementMapping
        case unknownRefinementMappingTarget
        case invalidRefinementParameterMapping
        case unsupportedRefinementTarget
        case stateDependentRefinementParameter
        case invalidFormalModuleParameter
        case duplicateFormalModuleParameter
        case unresolvedFormalModuleReplacement
        case unresolvedDirectModuleDependency
        case cyclicDirectModuleDependency
        case duplicateRenderedModuleDefinition
        case invalidControlLocationEncoding
        case unknownControlLocation
        case unknownReference
        case outOfScopeReference
        case assignmentToBinder
        case duplicateBinder
        case unresolvedImportedSymbol
        case rootWithoutBehavior
    }

    public let code: Code
    public let stage: Stage
    public let path: String
    public let expected: String
    public let actual: String
    public let nextSafeAction: String
    package var sourceOffset: Int?

    public init(
        code: Code,
        stage: Stage,
        path: String,
        expected: String,
        actual: String,
        nextSafeAction: String
    ) {
        self.code = code
        self.stage = stage
        self.path = path
        self.expected = expected
        self.actual = actual
        self.nextSafeAction = nextSafeAction
        sourceOffset = nil
    }

    public var description: String {
        "Compilation failed [\(code.rawValue)] at \(stage.rawValue) \(path). "
            + "Expected: \(expected). Actual: \(actual). "
            + "Next safe action: \(nextSafeAction)"
    }
}
