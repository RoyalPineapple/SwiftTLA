/// A value that has no faithful formal value, found when it is projected or checked.
public enum SourceModelIssue: Hashable, Sendable, CustomStringConvertible {
    public enum FiniteDomainProblem: String, Hashable, Sendable {
        case empty = "no finite values"
        case duplicate = "duplicate formal values"
    }

    /// A finite type whose values are empty or repeat a formal value.
    case finiteDomain(type: String, problem: FiniteDomainProblem)
    /// A value that its finite type does not declare.
    case finiteDomainValue(type: String, value: String)
    /// A set, dictionary or optional whose formal value would be ambiguous.
    case formalDeclaration(kind: String, name: String?, problem: String)

    public var description: String {
        switch self {
        case .finiteDomain(let type, let problem): "\(type): \(problem.rawValue)"
        case .finiteDomainValue(let type, let value): "\(value) is not a value of \(type)"
        case .formalDeclaration(let kind, let name, let problem): "\(name.map { "\(kind) '\($0)'" } ?? kind): \(problem)"
        }
    }
}
