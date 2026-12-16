import SwiftTLA

public struct BuildCheckParameter: Codable, Equatable, Sendable {
    public let name: String
    public let value: TLAValue

    fileprivate var hasStableEncoding: Bool {
        Self.hasStableEncoding(value)
    }

    private static func hasStableEncoding(_ value: TLAValue) -> Bool {
        switch value {
        case .int, .bool, .string, .constant: true
        case .tuple(let values): values.allSatisfy(Self.hasStableEncoding)
        case .record(let record): record.fields.allSatisfy { Self.hasStableEncoding($0.value) }
        case .set, .function: false
        }
    }
}

public enum BuildCheckStartSelection: String, Codable, Sendable {
    case currentSnapshot, configuredCandidates, sampledCandidates

    init(_ selection: NativeStartingSelection) {
        switch selection {
        case .currentSnapshot: self = .currentSnapshot
        case .configuredCandidates: self = .configuredCandidates
        case .sampledCandidates: self = .sampledCandidates
        }
    }
}

public struct BuildCheckScenarioScope: Codable, Equatable, Sendable {
    public let behavior: ModelBehavior
    public let startingSelection: BuildCheckStartSelection
    public let enumeratesAllInitialStates: Bool
    public let usesView: Bool
    public let viewOperator: String?
    public let viewName: String?
    public let fairnessProfile: String?
    public let formalSymmetry: String?
    public let hasActionConstraint: Bool
    public let hasStateConstraint: Bool?
    public let usesGlobalFreeze: Bool
}

/// One named host check bound to the scenario's actual selections.
public struct BuildCheckRequest: Codable, Equatable, Sendable {
    public let name: String
    public let model: String
    public let scenario: String
    public let compilationIdentity: String
    public let configuration: [BuildCheckParameter]?
    public let properties: [String: ValidationExpectation]
    public let deadlock: ValidationExpectation?
    public let scenarioScope: BuildCheckScenarioScope
    public let maximumStates: Int
    /// Deadline to enforce around the already compiled host process.
    public let timeoutSeconds: Double
    public let stateComparison: NativeStateComparison

    public init<S: ModelValidationScenario>(
        name: String, scenario: S, maximumStates: Int, timeoutSeconds: Double, stateComparison: NativeStateComparison = .exact
    ) throws {
        guard !name.isEmpty, !scenario.name.isEmpty, !S.modelDeclarationName.isEmpty, !scenario.compilationIdentity.isEmpty else {
            throw BuildCheckError.missingIdentity
        }
        guard maximumStates > 0, timeoutSeconds.isFinite, timeoutSeconds > 0 else { throw BuildCheckError.invalidBudget }
        guard scenario.checkingMode == .exhaustive, scenario.postconditionName == nil, try scenario.formalInteractions().isEmpty else {
            throw BuildCheckError.unsupportedSelection
        }
        let selected = scenario.checking.properties
        guard !selected.isEmpty || scenario.checking.checkDeadlock else { throw BuildCheckError.noRequirements }
        guard Set(scenario.expectations.keys) == selected, scenario.checking.checkDeadlock == (scenario.deadlockExpectation != nil) else {
            throw BuildCheckError.missingRequirement
        }
        var requirements: [String: ValidationExpectation] = [:]
        for (property, expected) in scenario.expectations {
            guard let propertyName = scenario.formalPropertyNames[property], !propertyName.isEmpty,
                  requirements.updateValue(expected, forKey: propertyName) == nil else { throw BuildCheckError.missingRequirement }
        }

        self.name = name
        model = S.modelDeclarationName
        self.scenario = scenario.name
        compilationIdentity = scenario.compilationIdentity
        configuration = try scenario.externalRunParameters()?.entries.map {
            BuildCheckParameter(name: $0.token.description, value: $0.value)
        }
        properties = requirements
        deadlock = scenario.deadlockExpectation
        scenarioScope = .init(behavior: scenario.behavior,
            startingSelection: scenario.usesSampledInitialStates ? .sampledCandidates : .configuredCandidates,
            enumeratesAllInitialStates: scenario.enumeratesAllInitialStates && !scenario.usesSampledInitialStates,
            usesView: scenario.usesView, viewOperator: scenario.selectedViewOperator, viewName: scenario.selectedViewName,
            fairnessProfile: scenario.selectedFairnessProfileName, formalSymmetry: scenario.selectedSymmetry,
            hasActionConstraint: S.Machine.hasActionConstraint, hasStateConstraint: S.Machine.hasStateConstraintForReport,
            usesGlobalFreeze: scenario.checking.globalFreeze != nil)
        self.maximumStates = maximumStates
        self.timeoutSeconds = timeoutSeconds
        self.stateComparison = stateComparison
    }

    func validate<S: ModelValidationScenario>(scenario: S) throws {
        guard self == (try Self(name: name, scenario: scenario, maximumStates: maximumStates, timeoutSeconds: timeoutSeconds,
                               stateComparison: stateComparison)) else { throw BuildCheckError.requestMismatch }
    }

    var hasStableCacheInputs: Bool {
        configuration?.allSatisfy(\.hasStableEncoding) == true && !scenarioScope.usesGlobalFreeze
    }
}

public enum BuildCheckError: Error, Equatable, Sendable, CustomStringConvertible {
    case missingIdentity
    case invalidBudget
    case noRequirements
    case missingRequirement
    case unsupportedSelection
    case requestMismatch
    case invalidOrigin
    case inconsistentReport

    public var description: String {
        switch self {
        case .missingIdentity: "Name the check, model and scenario and supply a compilation identity."
        case .invalidBudget: "A build check needs positive state and wall-clock limits."
        case .noRequirements: "Select at least one property or a deadlock expectation."
        case .missingRequirement: "Each selected check needs a unique formal name and an explicit expectation."
        case .unsupportedSelection: "Use an exhaustive scenario with property or deadlock expectations."
        case .requestMismatch: "The compiled scenario differs from the requested check."
        case .invalidOrigin: "Supply a run ID and the host tool versions for this invocation."
        case .inconsistentReport: "The report does not contain the requested checks and scope."
        }
    }
}
