/// A rule the gate enforces, by the stable id the macro, the build plugin and tests all use.
package enum GateRule: String, Sendable, CaseIterable {
    /// A refusal not yet given a rule of its own. Removed when the last one moves.
    case unsorted = "model-body"

    // What an author may write in a model (`Gate+Authoring.swift`).
    case oldWord = "renamed-model-word"
    case mutatingAccess = "mutating-method-access"
    case settableState = "settable-state"
    case staticStoredVar = "static-stored-var"
    case sharedPropertyName = "shared-property-name"
    case referenceState = "reference-type-state"
    case nestedReferenceType = "nested-reference-type"
    case processAccess = "process-access"
    case procedure = "process-procedure"
    case outputBetweenSteps = "output-between-steps"
    case actionCallsAction = "action-calls-action"
    case unsafeConstruct = "unsafe-construct"
    case hiddenInput = "hidden-input"
    case openDeclaration = "open-declaration"
    case unorderedIteration = "unordered-iteration"
    case unmarkedStep = "unmarked-step"
    case stepPlacement = "step-placement"
    case unawaitedStep = "unawaited-step"
    case stepCall = "step-call"
    case startingValuePlacement = "starting-value-placement"
    case assertionSite = "assertion-site"

    // The model's header: its marks and where they go.
    case markerPlacement = "marker-placement"
    case foreignModelWord = "foreign-model-word"
    case formalNameShape = "formal-name-shape"
    case displayLabelShape = "display-label-shape"

    // Processes.
    case processFamilyDomain = "process-family-domain"
    case procedureParameter = "procedure-parameter"

    // A preferred start, `static var initial: Self { .init(...) }`.
    case preferredStartShape = "preferred-start-shape"
    case preferredStartMissing = "preferred-start-missing"
    case preferredStartUnknownField = "preferred-start-unknown-field"
    case preferredStartRepeatedField = "preferred-start-repeated-field"

    // Statements in a step.
    case loopInStep = "loop-in-step"
    case unknownCall = "unknown-call"
    case localShape = "local-shape"
    case optionalTry = "optional-try"

    // Expressions.
    case typeMismatch = "type-mismatch"
    case resultType = "result-type"

    // Types of values.
    case handWrittenIdentity = "hand-written-identity"
    case valueStructMember = "value-struct-member"
    case domainType = "domain-type"

    // Members.
    case memberSetting = "member-setting"
    case memberBuiltTwice = "member-built-twice"

    // Claims.
    case alwaysStepShape = "always-step-shape"
    case stateDependentAssumption = "state-dependent-assumption"
    case unorderedFirst = "unordered-first"
}

extension Refusal {
    /// What a refusal says, with the names it needs. Each sentence is written once, here.
    enum Reason: Sendable, Equatable {
        case unsorted(String)
        case markerPlacement(mark: String, async: Bool)
        case foreignModelWord(String)
        case formalNameShape
        case displayLabelShape
        case processFamilyDomain
        case procedureParameter
        case preferredStartShape
        case preferredStartMissing(field: String)
        case preferredStartUnknownField(String)
        case preferredStartRepeatedField(String)
        case loopInStep
        case unknownCall(String)
        case localShape
        case optionalTry(String)
        case typeMismatch(String)
        case resultType(expected: String, found: String)
        case alwaysStepShape
        case stateDependentAssumption
        case domainType(String)
        case memberSetting(String)
        case memberBuiltTwice
        case handWrittenIdentity(owner: String, member: String, throughImplements: Bool)
        case valueStructMember
        case unorderedFirst(kind: String)

        var rule: GateRule {
            switch self {
            case .unsorted: .unsorted
            case .markerPlacement: .markerPlacement
            case .foreignModelWord: .foreignModelWord
            case .formalNameShape: .formalNameShape
            case .displayLabelShape: .displayLabelShape
            case .processFamilyDomain: .processFamilyDomain
            case .procedureParameter: .procedureParameter
            case .preferredStartShape: .preferredStartShape
            case .preferredStartMissing: .preferredStartMissing
            case .preferredStartUnknownField: .preferredStartUnknownField
            case .preferredStartRepeatedField: .preferredStartRepeatedField
            case .loopInStep: .loopInStep
            case .unknownCall: .unknownCall
            case .localShape: .localShape
            case .optionalTry: .optionalTry
            case .typeMismatch: .typeMismatch
            case .resultType: .resultType
            case .alwaysStepShape: .alwaysStepShape
            case .stateDependentAssumption: .stateDependentAssumption
            case .domainType: .domainType
            case .memberSetting: .memberSetting
            case .memberBuiltTwice: .memberBuiltTwice
            case .handWrittenIdentity: .handWrittenIdentity
            case .valueStructMember: .valueStructMember
            case .unorderedFirst: .unorderedFirst
            }
        }

        var message: String {
            switch self {
            case .unsorted(let text): text
            case .markerPlacement(let mark, let async):
                "Put @\(mark) on \(async ? "an async" : "an instance") method of a @TLAModel struct."
            case .foreignModelWord(let name): "Use @\(name) or @SwiftTLAMacros.\(name)."
            case .formalNameShape: "Give one formal name with one nonempty @TLAName(\"Name\")."
            case .displayLabelShape: "Use a nonempty literal display label: one @TLAName(label: \"Label\") without interpolation."
            case .processFamilyDomain: "A process family needs a fixed population. Give it a domain with `@In(...)`."
            case .procedureParameter: "Use an Int, Bool or String procedure parameter without a domain."
            case .preferredStartShape: "Give the preferred start with a single model initializer."
            case .preferredStartMissing(let field): "Choose a preferred start for `\(field)`."
            case .preferredStartUnknownField(let name):
                "`\(name)` is not a stored property of the model. Name each field by its Swift name."
            case .preferredStartRepeatedField(let name): "Name `\(name)` once in the preferred start."
            case .loopInStep:
                "A step has no loop: it is one atomic change. Write the values it leaves, or let a process take one turn at a time."
            case .optionalTry(let spelling):
                "`\(spelling)` is not in the subset: a step says no with `try #when(condition)`, and `try` alone passes that on."
            case .typeMismatch(let detail): "This does not type-check in the subset: \(detail)."
            case .resultType(let expected, let found): "This gives \(found), and it should give \(expected)."
            case .handWrittenIdentity(let owner, let member, let throughImplements):
                "`\(owner)` has a hand-written `\(member)`\(throughImplements ? " through `@_implements`" : ""); "
                    + "remove it and let Swift synthesize it."
            case .valueStructMember: "A struct of values holds only stored properties, written `var name: Type`."
            case .memberBuiltTwice: "Construct each model member once, here or in `init`."
            case .memberSetting(let name): "Supply the member's `\(name)` setting where you build it."
            case .domainType(let name): "The values in `@In` on `\(name)` are a finite collection of the field's type."
            case .stateDependentAssumption:
                "An `@Assumption` reads constants and settings only; a claim about state is an `@Invariant`."
            case .alwaysStepShape: "Write `.alwaysStep(on: value) { before, after in condition }`."
            case .localShape: "A local is `let name = value` in the subset; a model changes only its own properties."
            case .unorderedFirst(let kind):
                "A \(kind) has no first member: its order can change between runs. Use `#choose(from:) { test }` to pick one fixed member."
            case .unknownCall(let name):
                "`\(name)` is not a helper of the model, and a step calls only its own helpers and the subset's operations."
            }
        }
    }
}
