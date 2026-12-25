import SwiftParser
import SwiftSyntax

/// The code SwiftTLA's macros write into a gated module. It is part of the module, so an extension there can shadow a
/// name it calls just as it can shadow a word a model writes.
package enum ExpansionWords {
    /// The sources of the code SwiftTLA's macros write into the gated module: the macro implementations and the
    /// compiler whose Swift backend they run. `ExpansionWordsTests` reads them and checks that every name they write
    /// is in `words` and every label in `labels`.
    package static let sources = [
        "Sources/ModelExpansion", "Sources/DeclarationExpansion", "Sources/ModelPluginMacro", "Sources/Macros",
        "Sources/Compiler", "Sources/CompilerSupport", "Sources/CompilerStack"
    ]

    /// The names and argument labels written in the string literals of a macro implementation, that is, in the code it
    /// writes. A name counts when it follows a `.`, comes before `(` or `<`, starts with a capital, or is a literal of
    /// its own (`.identifier("get")`); a label is a name before a single `:`. Interpolations are left out: they write
    /// the author's names, which the gate reads in the author's code.
    package static func names(in source: String) -> (words: Set<String>, labels: Set<String>) {
        final class Literals: SyntaxVisitor {
            var texts: [String] = []
            override func visit(_ node: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind {
                texts.append(node.segments.map { segment in
                    segment.as(StringSegmentSyntax.self)?.content.text ?? " \u{1} "
                }.joined())
                return .skipChildren
            }
        }
        let literals = Literals(viewMode: .sourceAccurate)
        literals.walk(Parser.parse(source: source))
        var words: Set<String> = [], labels: Set<String> = []
        func isHead(_ c: Character) -> Bool { c == "_" || (c.isASCII && c.isLetter) }
        func isBody(_ c: Character) -> Bool { isHead(c) || (c.isASCII && c.isNumber) }
        for text in literals.texts {
            let characters = Array(text)
            var index = 0
            while index < characters.count {
                guard isHead(characters[index]), index == 0 || !isBody(characters[index - 1]) else {
                    index += 1
                    continue
                }
                let start = index
                while index < characters.count, isBody(characters[index]) { index += 1 }
                let name = String(characters[start..<index])
                var before = start - 1
                if before >= 0, characters[before] == "`" { before -= 1 }
                var after = index
                if after < characters.count, characters[after] == "`" { after += 1 }
                let next = after < characters.count ? characters[after] : " "
                var spaced = after
                while spaced < characters.count, characters[spaced] == " " { spaced += 1 }
                let whole = text.split(separator: " ", omittingEmptySubsequences: true) == [Substring(name)]
                if whole || name.first!.isUppercase || next == "(" || next == "<" || (before >= 0 && characters[before] == ".") {
                    words.insert(name)
                }
                if spaced < characters.count, characters[spaced] == ":",
                   spaced + 1 >= characters.count || characters[spaced + 1] != ":" {
                    labels.insert(name)
                }
            }
        }
        return (words, labels)
    }
}

extension ExpansionWords {
    /// Every name in `sources`, as `names` reads them.
    package static let words: Set<String> = [
        "A", "API", "ASCII", "Action", "ActionConstraint", "Actor", "Actual", "Add", "After", "Always",
        "AlwaysEventually", "Ambiguous", "An", "Any", "AnyOfMacro", "Array", "Assign", "Assumption",
        "AssumptionEvaluation", "AssumptionPrint", "At", "Atomic", "AuthoredBranchLocation",
        "AuthoredConfigurationMacro", "AuthoredStateMacro", "Await", "Bell", "Bind", "Binder", "Bool", "Boolean",
        "BooleanLiteralType", "Bound", "Break", "Build", "CASE", "CHOOSE", "CancellationError", "Candidates", "Cannot",
        "CaseIndex", "CaseIterable", "Check", "CheckReport", "CheckReportUnavailable", "CheckingContext",
        "CheckingRegisters", "Chime", "Choose", "ChooseMacro", "ClosedRange", "Compile", "CompiledModel",
        "CompilerPlugin", "Conditions", "Configuration", "ConfigurationDomainMacro", "Configure",
        "ConfiguredActorMachine", "ConfiguredGeneratedModel", "Constraint", "Continuations", "Control",
        "CustomStringConvertible", "Customer", "DEBUG", "DOMAIN", "Declaration", "Declare", "Decode", "Default",
        "Define", "Delivery", "Device", "Dictionary", "DirectRun", "Divide", "ENABLED", "EXCEPT", "Each", "Effect",
        "Effects", "Element", "EmptyModelConfiguration", "Enum", "Equality", "Equatable", "Error", "Eventually",
        "EventuallyAlways", "Every", "Exclude", "Exists", "Expect", "Expected", "ExplorationError", "Expr", "Express",
        "Fair", "Fairness", "FairnessAction", "FairnessRule", "FairnessTarget", "Field", "FiniteTLAValueDomain",
        "Fold", "For", "ForAll", "FormalActionCall", "FormalCall", "FormalCollectionElement", "FormalDefinition",
        "FormalDictionary", "FormalLambda", "FormalModuleParameter", "FormalNameMacro", "FormalPublicActionContract",
        "FormalSet", "FormalString", "FormalValueShape", "Function", "FunctionExpr", "Functions", "Gateway",
        "GeneratedMachineError", "GeneratedMachineStateDiagnostic", "GeneratedModelConfiguration",
        "GeneratedModelFieldIdentity", "GeneratedModelFields", "GeneratedModelMachine", "Give", "Greater",
        "GreaterOrEqual", "Hashable", "Helper", "ID", "If", "Import", "Imported", "In", "Independent", "Init",
        "InitialEvaluationFailure", "InitialEvaluationOutcomes", "Initialize", "InjectiveSequence", "Input", "Int",
        "IntRange", "IntegerLiteralType", "Interleaving", "Internal", "Ints", "Invalid", "Invariant", "IsInjective",
        "It", "Its", "JSON", "Keep", "KeyPath", "Kind", "Label", "LeadsTo", "Less", "LessOrEqual", "LetRec",
        "LexicographicallyPrecedesOrEquals", "Library", "Link", "Linked", "LinkedCopies", "LinkedDoor", "LinkedMacro",
        "LinkedReturnAddress", "Linux", "List", "LocalOperator", "LocalRecursion", "Machine",
        "MachineActionEvaluationFailure", "MachineActor", "MachineFairnessCondition", "MachineInvariant",
        "MachineValidationEvent", "MachineValidationObservation", "MachineValidationSummary", "MachineValidator",
        "Macro", "Make", "Mark", "Match", "Member", "MemberID", "Merge", "Missing", "Model", "ModelChecks",
        "ModelDefinition", "ModelExpansion", "ModelMacro", "ModelPluginMacro", "ModuleCall", "Modulo", "Move",
        "MovedCheck", "Multiply", "Mutating", "Name", "Nat", "NativeMachineEvaluationError", "NativeUnion",
        "NativeValue", "Negate", "Never", "Next", "NextState", "No", "NoWiredEffects", "NonEmptySubsets",
        "NoneEncodedOptionalElement", "OTHER", "Omit", "One", "OneOf", "OneOfMacro", "Only", "Optional", "Outer",
        "Output", "Outputs", "OwnAction", "OwnEffect", "OwnMachine", "Owned", "OwnedMacro", "OwnedOutputGraph",
        "OwnedState", "P", "Pair", "Parameter", "ParameterlessGeneratedModel", "PartialFunction", "PartialKeyPath",
        "Pass", "Pick", "Position", "Positions", "Print", "PrintT", "Process", "ProcessMacro", "ProcessWitnessMacro",
        "Profile", "Progress", "Property", "Protocol", "Provide", "PublicActionExpectation", "PublicActionResult",
        "PublicDispatchMachine", "Put", "Quadruple", "Qualify", "Quintuple", "RECURSIVE", "RandomElement",
        "RandomSubset", "Range", "ReachabilityGraph", "Reachable", "Read", "Recompile", "Record", "Refinement",
        "RefinementFailure", "Remove", "Rename", "Replace", "Report", "Request", "Requests", "Resolve", "Result",
        "Retain", "Rethrows", "Return", "Rewrite", "Rotation", "Rotations", "RunToCompletionError", "Scheduled",
        "Select", "Self", "Send", "Sendable", "SeqFromZSeq", "SequenceInserting", "SequenceMapping",
        "SequenceReplacing", "SequenceSwapping", "Sequences", "Service", "ServiceMachine", "ServiceMacro", "Services",
        "Set", "SetExpr", "Snapshot", "SnapshotInvariant", "SomeError", "SortedSequences", "Spec", "Specification",
        "Spell", "Starts", "State", "StateConstraint", "StateExpr", "StateHasher", "StateMachine", "StateView", "Step",
        "Store", "String", "StringLiteralType", "Subsets", "Subtract", "Sum", "Supply", "Swift", "SwiftCompilerPlugin",
        "SwiftParser", "SwiftQuotient", "SwiftRemainder", "SwiftSyntaxMacros", "SwiftTLA", "SwiftTLAGateRecord",
        "SwiftTLAMacros", "SwiftTLAModelExpansion", "SwiftTLAModelPlugin", "SwiftTLAModelPluginMacro",
        "SwiftTLAProfile", "SwiftTLATesting", "Symm", "Symmetry", "SystemAction", "SystemActionCall", "SystemActions",
        "SystemClaim", "SystemEffects", "SystemHandler", "SystemLift", "SystemLink", "SystemLinkReference",
        "SystemMachine", "SystemMachineError", "SystemMember", "SystemMemberMachine", "SystemMemberModel",
        "SystemMemberState", "SystemModel", "SystemModels", "SystemNameMark", "SystemNamed", "SystemNoAction",
        "SystemNoPayload", "SystemOutputKind", "SystemOutputSite", "SystemPassthrough", "SystemRequestMarks",
        "SystemScheduling", "SystemSpecification", "SystemUnnamedEffect", "SystemWire", "TLA",
        "TLAJSONStateProjection", "TLAJSONValue", "TLALibrary", "TLALinkage", "TLALinked", "TLAModel", "TLAName",
        "TLARecord", "TLAShared", "TLAStateProjection", "TLAStateProjectionDiagnostic", "TLATag", "TLAValue",
        "TLAValueType", "TLCComparison", "Take", "Takes", "Temporal", "TemporalCondition", "Terminating", "Test",
        "The", "They", "This", "Throws", "Token", "TotalMap", "TransitionEffectError", "TransitionEffectObservation",
        "Triple", "Tuple", "TupleExpr", "Two", "Type", "TypedExpression", "UNION", "UnconfiguredActorMachine",
        "UnconfiguredSystemMemberMachine", "Unfair", "Unsupported", "Use", "Value", "ValueSymmetryFacts",
        "ValueSymmetryModelFacts", "ValueSymmetryRecord", "Variable", "View", "Void", "What", "WhenMacro", "Where",
        "Whether", "WiredEffects", "Write", "ZIndices", "ZLen", "ZSeq", "ZSeqFromSeq", "ZSequences",
        "ZeroBasedSequence", "ZeroBasedSequences", "_", "_AuthoredLoad", "_AuthoredModelState", "_Carried",
        "_ControlLocation", "_EveryEffect", "_FormalHash", "_FormalKind", "_GeneratedRecordValue", "_LinkedCandidate",
        "_LinkedOperation_", "_LinkedOperations", "_LinkedRequest_", "_ModelBinding", "_ModelValue", "_ModelValueEnum",
        "_NativeDictionary", "_NativeFormalLiteral", "_NativeFormalValue", "_NativeMachineOperations",
        "_NativeProjectionCollector", "_NativeProjectionRecord", "_NativeProjectionSink",
        "_NativeRandomNumberGenerator", "_NativeSendOutcome", "_NativeSet", "_NativeSetIdentity", "_NativeString",
        "_NativeSystemGenerator", "_NativeViewKey", "_Operations", "_OperatorDepth", "_OwnedState",
        "_OwnedSystemLoading", "_OwnedSystemProjection", "_Payload", "_PublicActionChecking", "_Request",
        "_RunToCompletion", "_StopSuccessorTraversal", "_SwiftTLAHoldable", "_SwiftTLAService_", "_SwiftTLASystem",
        "_SystemCall_", "_SystemInvariantAggregate", "_SystemInvariantQueries", "_SystemOutputPayloadProbe",
        "_SystemOutputProbe", "_TLAActionPayloads", "_TLAConfiguration", "_TLAFiniteEnum", "_TLAProcessWitness",
        "_TLARecordValue", "_TLAState", "_TLAValueEnum", "_TLAVariantValue", "_Unnamed", "__SwiftTLAProjectionSink",
        "__binder", "__importedRecord", "__pcal_assert", "__pcal_initial_process", "__process_member", "__rangeEnd",
        "__rangeIndex", "__rangeStart", "__sequence", "__swifttlaFormalProjectionTokens",
        "__swifttlaInteractionProjection", "__swifttlaValidateViewStart", "__swifttlaViewSlots", "_acceptsArguments",
        "_actionLocations", "_appendNativeOutcome", "_applySelected", "_arrayElement", "_arriving", "_assertionHolds",
        "_assertionsHold", "_assigned", "_assumptionsHold", "_at", "_authoredDomain", "_authoredIsEnabled",
        "_authoredLoad", "_authoredLocation", "_authoredModel", "_authoredMove", "_authoredPosition",
        "_authoredPositions", "_authoredResult", "_authoredStep", "_authoredTemporal", "_authoredTemporalCondition",
        "_authoredTurn", "_awaits_", "_build", "_buildAuthoredModel", "_call", "_capture", "_captured", "_carry",
        "_checkAll", "_checkArrivalEvaluation", "_checkInteractions", "_checkModel", "_checkRefinement",
        "_checkReport", "_checkingOffsets", "_choose", "_claimIds", "_closedChoice", "_combineFormalHash",
        "_completeNativeInitialOutcomes", "_completedInitialStates", "_configuration", "_configurationFields",
        "_configurationIdentity", "_constraintHolds", "_documentation", "_effectObservations", "_effects",
        "_evaluatedValues", "_execution", "_failOwnedOutputs", "_fairnessGroupConditions",
        "_firstNativeEvaluationFailure", "_forEachAuthoredSuccessor", "_formalCall", "_formalContracts",
        "_formalEqualityClasses", "_formalHash", "_formalHashInputs", "_formalInteractions", "_formalKind",
        "_formalRecordDefault", "_formalRecordFieldName", "_formalRecordShape", "_formalRecordValue",
        "_formalSetIndex", "_formalValuesEqual", "_formallyEqual", "_handedValue", "_hasReply", "_initialStates",
        "_input_", "_insideAction", "_inside_", "_isEnabled", "_isIdle", "_isInput", "_lifted", "_linkedReplyRecorder",
        "_linkedResult", "_liveInputOutcomes", "_liveInsideOutcomes", "_liveMemberOutcomes", "_liveOutput",
        "_liveTurnOutcomes", "_liveTurnOutcomesByMember", "_loadedModel", "_location", "_machineForRefinement",
        "_mapNativeInitialOutcomes", "_mapNativeOutcomes", "_mark", "_memberIDPool", "_model", "_moves", "_native",
        "_nativeAllSatisfy", "_nativeAppendBranchYield", "_nativeAuthoredSet", "_nativeAuthoredString",
        "_nativeAuthoredStringKeyedDictionary", "_nativeAuthoredStringsEqual", "_nativeBranchYieldBuffer",
        "_nativeCandidateSet", "_nativeCheckedProjection", "_nativeChoose", "_nativeCollectSendOutcome",
        "_nativeContains", "_nativeConvert", "_nativeCount", "_nativeDepth", "_nativeDictionary",
        "_nativeDistinctMembers", "_nativeDomainMatches", "_nativeEqual", "_nativeExpression", "_nativeFilter",
        "_nativeFlatMap", "_nativeFold", "_nativeFormalInt", "_nativeFormalLiteral", "_nativeFormalProjection",
        "_nativeFormalProjectionEntry", "_nativeFormalProjectionToken", "_nativeFormalRecord", "_nativeFormalString",
        "_nativeFormalStringKeyedDictionary", "_nativeFormalValue", "_nativeFunctionContains", "_nativeFunctionDomain",
        "_nativeFunctionInserting", "_nativeFunctionRemoving", "_nativeFunctionSet", "_nativeFunctionUpdated",
        "_nativeFunctionUpdatedIfChanged", "_nativeFunctionValue", "_nativeInitialCandidates", "_nativeInitialFailure",
        "_nativeInitialOutcomes", "_nativeInsertCandidate", "_nativeInt", "_nativeIntInitialMatches",
        "_nativeIntMaximum", "_nativeIntMinimum", "_nativeIntSum", "_nativeIntegerDomainMatches",
        "_nativeIntegerRange", "_nativeIntegerRangeBounds", "_nativeIntegerSet", "_nativeIsModelEvaluationFailure",
        "_nativeIsSubset", "_nativeLess", "_nativeLexicographicallyPrecedes", "_nativeMap",
        "_nativeMaximumRecursiveDepth", "_nativeOperatorBody", "_nativeOrder", "_nativePowerSet",
        "_nativePublishBranchYields", "_nativeRandomElement", "_nativeRandomFunctionInitialSupport",
        "_nativeRandomFunctionSubset", "_nativeRandomSubset", "_nativeRandomSubsetInitialSupport", "_nativeRecordKeys",
        "_nativeRefinementRawValue", "_nativeReportFieldList", "_nativeReportFields", "_nativeSelectedSendOutcome",
        "_nativeSendIsEnabled", "_nativeSequenceAppend", "_nativeSequenceConcatenate", "_nativeSequenceDomain",
        "_nativeSequenceElement", "_nativeSequenceElements", "_nativeSequenceFunctionValue", "_nativeSequenceHead",
        "_nativeSequenceOffsets", "_nativeSequencePrefix", "_nativeSequenceRemoving", "_nativeSequenceSet",
        "_nativeSequenceTail", "_nativeSequenceUpdated", "_nativeSet", "_nativeSetContains", "_nativeSetDifference",
        "_nativeSetIntersection", "_nativeSetUnion", "_nativeSorted", "_nativeStringSet", "_nativeSwiftString",
        "_nativeTypeParameterValues", "_nativeUnionAll", "_nativeValidateRandomSubsetCount",
        "_nativeValidateViewInitialValue", "_nativeValueRank", "_nativeWithoutWriteHistory", "_noteRefusal",
        "_operations", "_operations_", "_originalValue", "_output", "_ownMachine", "_ownedModel", "_ownedOutputsStart",
        "_ownedState", "_pendingDeliveries", "_position", "_projectConfiguration", "_projected", "_property",
        "_randomNativeOutcome", "_read", "_readInvariant", "_readView", "_received", "_recordAuthoredEffect",
        "_recordOrder", "_recordUnsupportedModelCheck", "_record_", "_reductionConfiguration", "_refinementCase",
        "_refinementConfiguration", "_refinementField", "_refinementFunction", "_refinementInteger",
        "_refinementMapping", "_refinementString", "_refinementValue", "_replacementValue", "_reportValue",
        "_requester", "_requesting", "_restoringField", "_restoringReductionState", "_runCheckInChild", "_runStep",
        "_runTracedCheckInChild", "_search", "_sendOutcome", "_send_", "_sequenceValue", "_serviceProperty",
        "_singleNativeOutcome", "_starts", "_successors", "_swiftTLAArriving", "_swiftTLACarried",
        "_swiftTLACheckCalls", "_swiftTLAChecks_", "_swiftTLAConfiguration", "_swiftTLAGateRecorded",
        "_swiftTLAIsIdle", "_swiftTLALoaded", "_swiftTLAMark_", "_swiftTLAMembersMakeNoServiceCalls",
        "_swiftTLAMovedChecks", "_swiftTLAMovedChecks_", "_swiftTLAOutputDigest", "_swiftTLAOutputGraph",
        "_swiftTLAPendingDeliveries", "_swiftTLAPosition", "_swiftTLAProcessDomain", "_swiftTLAProject",
        "_swiftTLARequester", "_swiftTLAStateDefault_", "_swiftTLATerminating", "_swiftTLAValueSymmetry", "_symmetry_",
        "_systemActionName", "_systemFormalCall", "_systemInsideSteps", "_systemModel", "_systemOutput",
        "_systemOutputName", "_systemOutputPayload", "_systemParameter", "_systemPassthroughDescription",
        "_systemReceiving", "_systemReleased", "_systemRequesting", "_systemRequestingCopies", "_systemStep",
        "_systemSteps", "_systemStored", "_systemTakeInPlace", "_systemTurnSteps", "_takeMemberTurnInPlace",
        "_takeOwnedCopyOutputs", "_takeOwnedOutputs", "_to", "_typedFunctionEntry", "_unavailableProcessCall",
        "_validateConfiguration", "_value", "_valueSymmetryFacts", "_view", "_viewProjection", "_visitAction",
        "_visitActionCandidates", "_visitFormalProjection", "_visitFormalValue", "_visitNativeInitialBranch",
        "_visitOutcomes", "_visitSuccessors", "_when", "_withAuthoredEnabledness", "action", "actionCall",
        "actionCandidates", "actionConstraint", "actionConstraintNames", "actionFork", "actions", "add", "admit",
        "all", "allCases", "allSatisfy", "allSorted", "always", "alwaysEventually", "alwaysStep", "ambiguousAction",
        "ambiguousInitialState", "ambiguousStep", "and", "any", "anyOf", "append", "appending", "apply", "applying",
        "arguments", "arity", "arms", "array", "as", "assign", "assume", "assuming", "assumptionsHold", "at",
        "authoredBranchLocations", "authoredInvariantLocations", "authoredTurn", "available", "binder", "binding",
        "bindings", "body", "bool", "boolean", "branch", "byParity", "callAsFunction", "callback",
        "cancellationInterval", "candidate", "canonicalSwiftString", "capture", "cardinality", "case", "cause",
        "check", "checkDeadlock", "checkedActionInputs", "checking", "choose", "claimSwiftNames", "claims", "class",
        "closed", "code", "column", "combine", "compactMap", "compiler", "completed", "concatenating", "condition",
        "conditional", "configuration", "configurationMismatch", "configurations", "constant", "constants",
        "constraint", "contains", "contentsOf", "continue", "control", "controlLocation", "controlLocations",
        "conversion", "cooks", "copies", "copiesFrom", "count", "counts", "currentProcess", "deadlock", "declaration",
        "declarationLayout", "declarations", "decode", "default", "defaultValue", "define", "definitionName",
        "definitions", "deinit", "depth", "describe", "describeEffects", "describeFieldsForReport",
        "describeForReport", "description", "devices", "diagnostic", "dictionary", "difference", "divide", "domain",
        "dropFirst", "dropLast", "e", "effects", "effectsType", "elementsEqual", "else", "empty", "enabled",
        "enabledAction", "enabledActions", "enabledness", "entries", "entry", "enumerated", "equal", "equalityClasses",
        "evaluateAssumptions", "evaluated", "eventually", "eventuallyAlways", "eventuallyIfEver", "exact", "except",
        "exists", "existsAction", "expand", "expect", "expr", "expression", "extendsModules", "f", "facts", "failing",
        "failure", "fairness", "fairnessConditions", "fairnessProfile", "fairnessProfiles", "fallback", "false",
        "family", "fatalError", "field", "fields", "fifth", "file", "fileprivate", "filled", "filter", "filtering",
        "finalize", "finished", "finite", "finiteValue", "finiteValues", "first", "firstIndex", "firstMatch",
        "firstValue", "flatMap", "flatMapping", "flattened", "fold", "foldRight", "forAll", "forKey", "forall",
        "formIntersection", "formUnion", "formal", "formalCall", "formalIdentityFields", "formalIdentityPayloads",
        "formalNames", "formalOperators", "formalParameters", "formalProjection", "formalPropertyNames",
        "formalString", "formalValue", "fourth", "from", "function", "functionArgumentOutsideDomain",
        "functionLiteral", "functionSet", "generated", "generatedRefinements", "get", "getter", "given",
        "greaterOrEqual", "greaterThan", "guard", "hasSameConfiguration", "hash", "hasher", "head", "id",
        "identifiers", "identity", "if", "ifThenElse", "implicitTerminal", "importConfigurations", "imports", "in",
        "index", "indices", "init", "initial", "initialCheckingRegisters", "initialMachines", "initialOutcomes",
        "initialization", "initializations", "input", "inputs", "insert", "inserting", "instances", "int", "integer",
        "integerDivide", "integerFunction", "integerRange", "integerSet", "internal", "intersection",
        "invalidInitialState", "invalidKey", "invalidRequest", "invalidValue", "invariant", "invariantProperties",
        "invariants", "isDisjoint", "isEmpty", "isEnabled", "isEqual", "isIdle", "isIn", "isSubset", "isSuperset",
        "item", "joined", "key", "keyOrder", "keys", "kitchen", "label", "lambda", "lazy", "leadsTo", "leaf", "left",
        "leftBy", "length", "lengths", "lessOrEqual", "lessThan", "let", "letIn", "letValue",
        "lexicographicallyPrecedes", "lexicographicallyPrecedesOrEquals", "lhs", "librarySource", "lifted", "line",
        "list", "literal", "load", "local", "locals", "location", "losslessSet", "lower", "m", "make", "makeMachine",
        "map", "mapValues", "mapping", "mappings", "mark", "matchedReachabilityProperties", "matching", "max",
        "maximumLength", "maximumStates", "member", "memberMismatch", "memberProperties", "members", "method", "min",
        "minus_", "missing", "model", "modelValue", "module", "moduleInstances", "moduleName", "modulo", "movedChecks",
        "multiply", "mutating", "name", "named", "namedValue", "negate", "next", "nextState", "nil", "noDoubleSale",
        "noInitialState", "noMatchingCase", "noMatchingSuccessor", "node", "nodes", "nominalRecord", "none", "not",
        "notEqual", "object", "of", "on", "onEvaluationFailure", "oneBased", "oneOf", "op", "open", "operation",
        "operator", "operatorApplication", "operatorLambda", "operatorName", "operatorParameter", "operators", "or",
        "order", "os", "otherwise", "output", "outputs", "over", "overriding", "own", "package", "parameter",
        "parameters", "payload", "pc", "pending", "pendingDeliveries", "perform", "popLast", "position",
        "positionDomain", "position_", "powerSet", "precedes", "preconditionFailure", "predicate", "prefix",
        "prepared", "prepending", "present", "preserving", "previousValue", "print", "printT", "printed", "private",
        "procedureStack", "process", "processLocalFamily", "program", "programCounter", "projected",
        "projectedFairness", "projection", "properties", "property", "public", "randomElement", "randomSubset",
        "range", "raw", "rawValue", "reachability", "reachabilityProperties", "reachable", "record", "recordAccess",
        "recordFieldUnavailable", "recordFields", "recordLiteral", "recursionDepthExceeded", "recursive",
        "recursiveFuncs", "recursiveFunctions", "reduce", "reference", "refinement", "refinementFailures",
        "refinementTarget", "remove", "removeAll", "removeFirst", "removeLast", "removeValue", "removing",
        "removingValue", "repeating", "replacement", "replacements", "reply", "requestedEffects", "requesting",
        "requests", "resolution", "result", "retired", "return", "returned", "returning", "rhs", "right", "rotation",
        "rotations", "run", "runToCompletion", "s", "sampledInitialMachines", "satisfies", "satisfiesActionConstraint",
        "satisfiesAll", "satisfiesStateConstraint", "saved_", "scope", "second", "secondValue", "selectBool",
        "selectInt", "selectedInitialMachine", "selecting", "self", "send", "sentTo_", "sequence",
        "sequenceFromFunction", "sequenceSelect", "sequenceSet", "sequences", "service", "set", "setFilter", "setMap",
        "singleton", "site", "slot", "snapshot", "some", "sorted", "source", "sourceIssue", "stack",
        "standardErrorContent", "standardLinkedDeclarations", "standardOutputContent", "startingWith", "state",
        "stateConstraintNames", "stateExpr", "static", "step", "storageRestrictions", "store", "stored",
        "storedCopies", "stored_", "string", "stringFunction", "stringSet", "strong", "strongFairness",
        "strongFairnessActionCall", "strongFairnessActionGroup", "strongFairnessEachAction",
        "strongFairnessEachActionGroup", "strongFairnessNext", "stutteringStep", "subject", "subscript", "subset",
        "subsets", "subsetsOf", "subtract", "subtracting", "success", "successor", "successors", "sum", "swapAt",
        "swiftLetValue", "swiftLocal", "swiftQuotient", "swiftRemainder", "symmetrySets", "tail", "takeInPlace",
        "taking", "target", "temporal", "temporalProperties", "temporalPropertyIds", "then", "third", "through",
        "throws", "tlaValue", "to", "trigger", "true", "try", "tuple", "tupleAccess", "tupleAppend", "tupleConcat",
        "tupleDynamicAccess", "tupleFields", "tupleHead", "tupleIndexOutsideDomain", "tupleInsert", "tupleLength",
        "tupleLiteral", "tuplePrefix", "tupleRemove", "tupleReplace", "tupleSwap", "tupleTail", "turn", "type",
        "typeMismatch", "typeParameterValues", "typedEmptySet", "unbounded", "unchanged", "union", "unionAll",
        "uniqueKeysWithValues", "unknown", "update", "updateValue", "updated", "updating", "updatingValue", "upper",
        "utf8", "v1", "value", "valueOrder", "valueParameter", "values", "var", "variable", "variables", "variant",
        "variantLiteral", "variantSwitch", "vars", "view", "views", "violatedInvariants", "visit", "visitSuccessors",
        "visitValidationOutcomes", "vote", "wasOnlyRequest", "weak", "weakFairness", "weakFairnessActionCall",
        "weakFairnessActionGroup", "weakFairnessEachAction", "weakFairnessEachActionGroup", "weakFairnessNext",
        "weakFairnessNextPreserving", "when", "where", "with", "words", "wrap", "zeroBased", "zip"
    ]
    /// Every argument label in `sources`.
    package static let labels: Set<String> = [
        "Action", "Actual", "Candidates", "CheckingRegisters", "Configuration", "Delivery", "Effect", "Expected",
        "FairnessTarget", "Label", "Linked", "ModelMacro", "Never", "Output", "Outputs", "Positions", "Property",
        "Requests", "Snapshot", "State", "StringLiteralType", "SystemActions", "SystemEffects", "TLAValue", "Value",
        "Where", "_", "_ControlLocation", "_EnabledStep", "_ModelValue", "_StopSuccessorTraversal",
        "__swifttlaFormalProjectionTokens", "_action", "_actionLocations", "_actions", "_appendedValue",
        "_arrayElement", "_arriving", "_base", "_bindings", "_box", "_carry", "_compilationIdentity", "_configuration",
        "_configurationFields", "_configurationIdentity", "_copy", "_direct", "_domainKeys", "_domainTable",
        "_evaluatedValues", "_execution", "_fairness", "_fairnessGroupNames", "_formalEqualityClasses",
        "_formalFairnessGroupNames", "_formalHashInputs", "_formalKind", "_formalSetIndex", "_formalViewNames",
        "_generatedView", "_hasReplies", "_hasUnfinishedProcess", "_ids", "_inputNames", "_leftValue", "_lift",
        "_links", "_liveInsideStepCount", "_liveState", "_loaded", "_member", "_model", "_modelDeclarationName",
        "_models", "_moving", "_nativeDepth", "_number", "_offset", "_outputSites", "_pendingReturns", "_position",
        "_property", "_recordLeft", "_recordRight", "_recursiveEvaluation", "_refinementValue", "_reply", "_request",
        "_requester", "_requirements", "_requiring", "_rightValue", "_sampleRandomSubset", "_samplesStarts", "_saved",
        "_selectedInitial", "_sequenceValue", "_start", "_state", "_swiftTLAArriving", "_swiftTLACarried",
        "_swiftTLAConfiguration", "_swiftTLADeclaration", "_swiftTLAGateRecorded", "_swiftTLAGeneratedSwift",
        "_swiftTLALoading", "_swiftTLAMoving", "_swiftTLAOutputDigest", "_swiftTLAOutputGraph", "_swiftTLAOwned",
        "_swiftTLAPendingDeliveries", "_swiftTLAPosition", "_swiftTLARequester", "_swiftTLAState",
        "_swiftTLASystemLoading", "_swiftTLAValue", "_swiftTLAValueSymmetry", "_systemInsideStepCount", "_tlaSource",
        "_to", "_turn", "_valueSymmetry", "_viewNames", "a", "abstractBehavior", "action", "actions", "actual",
        "address", "after", "allCases", "ambiguous", "and", "anyOf", "apply", "arguments", "arity", "arm", "arms",
        "arriving", "as", "assignment", "at", "atLevel", "authoredBranchLocations", "authoredInvariantLocations",
        "base", "before", "behavior", "bindings", "body", "box", "build", "by", "call", "calls", "capacity", "carried",
        "carrying", "cases", "cause", "changes", "check", "checking", "checksDeadlock", "choosesAmong",
        "claimSwiftNames", "claims", "closure", "column", "configuration", "configurationForReport", "contains",
        "contentsOf", "context", "copies", "copiesFrom", "copiesOf", "decoded", "default", "defaultValue", "delivery",
        "depth", "describing", "description", "devices", "digest", "direct", "displayNames", "dropped", "dropping",
        "eachId", "effect", "effects", "effectsType", "else", "emit", "emits", "empty", "enabledActions", "endColumn",
        "endLine", "entry", "enum", "enumerate", "enums", "error", "evaluatingInitialBindings",
        "evaluatingInitializerOrdinal", "execution", "expected", "failed", "failing", "failure", "failures",
        "fairness", "family", "field", "fieldIdentities", "fields", "file", "fileID", "filePath", "finished",
        "finiteValues", "fixed", "for", "forKey", "formal", "formalIdentityFields", "formalIdentityPayloads",
        "formalJSON", "formalName", "formalNames", "formalPropertyNames", "formalValue", "formalValueShape", "forming",
        "forwarding", "from", "fromRight", "gateRecorded", "generator", "graph", "group", "handler", "handlers",
        "hasActionConstraint", "hasProcess", "hasStateConstraintForReport", "hasher", "identifier", "identity", "idle",
        "implicitTerminal", "in", "initial", "initialMachines", "initialOutcomes", "initializes", "input",
        "interactions", "into", "invariant", "invariantProperties", "isEmpty", "isIdle", "isStrong", "isSymmetric",
        "it", "items", "keepingCapacity", "key", "keyPath", "label", "length", "let", "level", "lhs", "limit",
        "limited", "line", "linked", "literals", "load", "local", "location", "loop", "lower", "machine", "macroSpecs",
        "make", "mapping", "match", "matches", "matching", "maximumStates", "maximumSteps", "member", "memberAction",
        "members", "message", "method", "missing", "model", "modelCompilationIdentity", "more", "moving", "name",
        "named", "namesWord", "ndefault", "next", "nextState", "number", "observe", "observing", "of", "on",
        "onEvaluationFailure", "one", "only", "operation", "operations", "orderedBy", "orderedFields", "other", "out",
        "outcome", "output", "outputs", "own", "ownAction", "owned", "ownedOutputGraph", "parameter", "parameters",
        "passthroughs", "path", "pendingDeliveries", "perform", "plugin", "position", "positionDomain", "prints",
        "probe", "process", "processExitsWith", "producers", "project", "projectingBefore", "properties", "property",
        "propertyDisplayNames", "providingMacros", "queueOverfill", "rawValue", "reach", "reachabilityProperties",
        "read", "reason", "receives", "records", "recovering", "refinementProperties", "registers", "reply", "request",
        "requester", "requests", "requirement", "response", "result", "results", "retained", "returningFrom",
        "returns", "rhs", "role", "roles", "run", "sampled", "satisfied", "satisfiesAll", "selected", "selecting",
        "self", "sender", "sendingTo", "separator", "service", "set", "settings", "shape", "since", "sink", "site",
        "snapshot", "source", "sourceString", "stands", "state", "states", "step", "steps", "stopOnReachability",
        "stopOnViolation", "struct", "subset", "successor", "swiftName", "swiftNames", "syntax", "system", "taken",
        "target", "texts", "them", "then", "tlaLinkage", "tlaSwiftName", "tlaValue", "to", "token", "tracing", "true",
        "turn", "type", "unacceptedMessage", "uniqueKeysWithValues", "unwrap", "upTo", "upper", "using", "valid",
        "validating", "value", "values", "view", "visibility", "visit", "wasOnlyRequest", "where", "wires", "with",
        "wrap", "written", "yet"
    ]
}
