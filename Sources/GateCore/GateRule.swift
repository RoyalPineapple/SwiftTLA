import SwiftTLACheckedModel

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
    case sharedFormalName = "shared-formal-name"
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
    case helperCycle = "helper-cycle"
    case mutatingHelperName = "mutating-helper-name"
    case helperParameterShape = "helper-parameter-shape"
    case argumentLabel = "argument-label"
    case argumentType = "argument-type"
    case helperBodyShape = "helper-body-shape"
    case typeOutsideSubset = "type-outside-subset"
    case casePatternShape = "case-pattern-shape"
    case caseConditionShape = "case-condition-shape"
    case setCompactMap = "set-compact-map"
    case caseValues = "case-values"
    case recursiveDomain = "recursive-domain"
    case unknownMember = "unknown-member"
    case temporalShape = "temporal-shape"
    case domainField = "domain-field"
    case unknownName = "unknown-name"
    case helperResult = "helper-result"
    case genericHelperCycle = "generic-helper-cycle"
    case lastOutputsOutsideInvariant = "last-outputs-outside-invariant"
    case unorderedFirst = "unordered-first"
    case caseSpelling = "case-spelling"
    case unhashableState = "unhashable-state"
}

extension Refusal {
    /// What a refusal says, with the names it needs. Each sentence is written once, here.
    enum Reason: Sendable, Equatable {
        case unsorted(String)
        /// An authoring or header check, whose sentence is written beside its own check.
        case checked(GateRule, String)
        case markerPlacement(mark: String, async: Bool)
        case foreignModelWord(String)
        case formalNameShape
        case sharedFormalName(String, kind: String)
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
        case helperCycle(String)
        case mutatingHelperName
        case helperParameterShape
        case argumentLabel(String)
        case argumentType(function: String, parameter: String, type: String)
        case helperBodyShape
        case typeOutsideSubset(String)
        case casePatternShape
        case caseConditionShape
        case setCompactMap(String)
        case caseValues(family: String, name: String)
        case recursiveDomain(String)
        case unknownMember(type: String, member: String)
        case temporalShape
        case domainField(of: String, names: String)
        case unknownName(String)
        case helperResult
        case genericHelperCycle
        case lastOutputsOutsideInvariant
        case domainType(String)
        case memberSetting(String)
        case memberBuiltTwice
        case handWrittenIdentity(owner: String, member: String, throughImplements: Bool)
        case valueStructMember
        case unorderedFirst(kind: String)
        case caseSpelling(type: String, text: String)
        case unhashableState(String)

        var rule: GateRule {
            switch self {
            case .unsorted: .unsorted
            case .checked(let rule, _): rule
            case .markerPlacement: .markerPlacement
            case .foreignModelWord: .foreignModelWord
            case .formalNameShape: .formalNameShape
            case .sharedFormalName: .sharedFormalName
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
            case .helperCycle: .helperCycle
            case .mutatingHelperName: .mutatingHelperName
            case .helperParameterShape: .helperParameterShape
            case .argumentLabel: .argumentLabel
            case .argumentType: .argumentType
            case .helperBodyShape: .helperBodyShape
            case .typeOutsideSubset: .typeOutsideSubset
            case .casePatternShape: .casePatternShape
            case .caseConditionShape: .caseConditionShape
            case .setCompactMap: .setCompactMap
            case .caseValues: .caseValues
            case .recursiveDomain: .recursiveDomain
            case .unknownMember: .unknownMember
            case .temporalShape: .temporalShape
            case .domainField: .domainField
            case .unknownName: .unknownName
            case .helperResult: .helperResult
            case .genericHelperCycle: .genericHelperCycle
            case .lastOutputsOutsideInvariant: .lastOutputsOutsideInvariant
            case .domainType: .domainType
            case .memberSetting: .memberSetting
            case .memberBuiltTwice: .memberBuiltTwice
            case .handWrittenIdentity: .handWrittenIdentity
            case .valueStructMember: .valueStructMember
            case .unorderedFirst: .unorderedFirst
            case .caseSpelling: .caseSpelling
            case .unhashableState: .unhashableState
            }
        }

        var message: String {
            switch self {
            case .unsorted(let text), .checked(_, let text): text
            case .markerPlacement(let mark, let async):
                "Put @\(mark) on \(async ? "an async" : "an instance") method of a @TLAModel struct."
            case .foreignModelWord(let name): "Use @\(name) or @SwiftTLAMacros.\(name)."
            case .formalNameShape: "Give one formal name with one nonempty @TLAName(\"Name\")."
            case .sharedFormalName(let name, let kind):
                "Two \(kind)s are named `\(name)` in TLA+, where one module has one definition for each name. "
                    + "Give each \(kind) its own name."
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
            case .domainType(let name): "The values in `@In` on `\(name)` are a finite collection of its type."
            case .helperCycle(let name): "`\(name)` calls itself, directly or through another helper; that is not in the subset yet."
            case .mutatingHelperName: "Give each mutating helper its own name."
            case .helperParameterShape: "A mutating helper takes named value parameters without defaults."
            case .argumentLabel(let name): "Pass each argument of `\(name)` with its declared label."
            case .argumentType(let function, let parameter, let type): "`\(function)` takes `\(parameter)` as `\(type)`."
            case .helperBodyShape:
                "A helper's body is `let`, `if`, `guard`, `switch` and `return` in the subset, and every path ends in a value."
            case .typeOutsideSubset(let type): "The type `\(type)` is not in the subset."
            case .casePatternShape: "Write a case as `.name` or `.name(let value)`."
            case .caseConditionShape: "After the first condition, give Boolean tests."
            case .setCompactMap(let name): "`.\(name)` on a set gives an array in no fixed order; write `Set(values.\(name) { ... })`."
            case .unknownMember(let type, let member): "Value of type '\(type)' has no member '\(member)'."
            case .helperResult: "A function that is not an `@Action` returns a value and changes nothing, in the subset."
            case .genericHelperCycle: "A helper that takes a closure cannot call itself."
            case .unknownName(let name): "`\(name)` is not a property, parameter or `let` of this model."
            case .domainField(let name, let field):
                "`@In` on `\(name)` names a value declared before it; `\(field)` is not one."
            case .temporalShape:
                "Use a temporal operator such as `.eventually(p)`, `.eventuallyIfEver(p, q)` or `.all([first, second])`."
            case .lastOutputsOutsideInvariant:
                "`lastOutputs` is what the move into this state said, which only the checker knows. Read it only in an @Invariant."
            case .recursiveDomain(let name):
                "`\(name)` holds itself, so it has no finite domain of all its values; choose from an explicit finite domain."
            case .caseValues(let family, let name): "`\(family)` has no single case `.\(name)` with these values."
            case .stateDependentAssumption:
                "An `@Assumption` reads constants and settings only; a claim about state is an `@Invariant`."
            case .alwaysStepShape: "Write `.alwaysStep(on: value) { before, after in condition }`."
            case .localShape: "A local is `let name = value` in the subset; a model changes only its own properties."
            case .unorderedFirst(let kind):
                "A \(kind) has no first member: its order can change between runs. Use `#choose(from:) { test }` to pick one fixed member."
            case .unknownCall(let name):
                "`\(name)` is not a helper of the model, and a step calls only its own helpers and the subset's operations."
            case .caseSpelling(let type, let text): "Two cases of `\(type)` are written `\(text)` outside Swift."
            case .unhashableState(let name):
                "State holds `\(name)`, an enum with payloads, so it must be `Hashable`: write `enum \(name): Hashable`."
            }
        }
    }
}

extension ModelType {
    /// The type as an author writes it in Swift, for refusals.
    var swiftSpelling: String {
        switch self {
        case .bool: "Bool"
        case .int: "Int"
        case .string: "String"
        case .range(.closed): "ClosedRange<Int>"
        case .range(.halfOpen): "Range<Int>"
        case .set(let element): "Set<\(element.swiftSpelling)>"
        case .array(let element): "[\(element.swiftSpelling)]"
        case .optional(let wrapped): "\(wrapped.swiftSpelling)?"
        case .recursiveEnum(let name), .key(let name): name
        case .enumeration(let declared): declared.name
        case .record(let declared): declared.name
        case .totalMap(let key, let value): "TotalMap<\(key.swiftSpelling), \(value.swiftSpelling)>"
        case .dictionary(let key, let value): "[\(key.swiftSpelling): \(value.swiftSpelling)]"
        case .identifier(let model): "MemberID<\(model)>"
        }
    }
}
