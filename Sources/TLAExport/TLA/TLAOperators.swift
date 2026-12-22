/// The TLA+ operators the export writes, each with SANY's precedence range.
///
/// The ranges are SANY's (`tla2sany/parser/Operators.java`). They are repeated here because
/// TLAPlusSyntax keeps its table internal; `PrecedenceTests` checks every row against the
/// library's parser, so a wrong number fails a test and cannot reach a module.
public enum TLAInfixOperator: String, CaseIterable, Sendable {
    case implies = "=>"
    case equivalent = "<=>"
    case leadsTo = "~>"
    case and = "/\\"
    case or = "\\/"
    case equal = "="
    case notEqual = "/="
    case less = "<"
    case lessOrEqual = "<="
    case greater = ">"
    case greaterOrEqual = ">="
    case isIn = "\\in"
    case notIn = "\\notin"
    case subsetOrEqual = "\\subseteq"
    case union = "\\union"
    case intersection = "\\intersect"
    case setDifference = "\\"
    case range = ".."
    case plus = "+"
    case minus = "-"
    case times = "*"
    case integerDivision = "\\div"
    case modulus = "%"
    case concatenation = "\\o"
    case functionMerge = "@@"
    case functionPair = ":>"

    /// `1..3` is written tight, as TLA+ authors write it; every other operator is spaced.
    var isSpaced: Bool { self != .range }

    var precedence: TLAPrecedence {
        switch self {
        case .implies: TLAPrecedence(10, 10, .none)
        case .equivalent, .leadsTo: TLAPrecedence(20, 20, .none)
        case .and, .or: TLAPrecedence(30, 30, .left)
        case .equal, .notEqual, .less, .lessOrEqual, .greater, .greaterOrEqual, .isIn, .notIn, .subsetOrEqual:
            TLAPrecedence(50, 50, .none)
        case .functionMerge: TLAPrecedence(60, 60, .left)
        case .functionPair: TLAPrecedence(70, 70, .none)
        case .union, .intersection: TLAPrecedence(80, 80, .left)
        case .setDifference: TLAPrecedence(80, 80, .none)
        case .range: TLAPrecedence(90, 90, .none)
        case .plus: TLAPrecedence(100, 100, .left)
        case .minus: TLAPrecedence(110, 110, .left)
        case .modulus: TLAPrecedence(100, 110, .none)
        case .times, .concatenation: TLAPrecedence(130, 130, .left)
        case .integerDivision: TLAPrecedence(130, 130, .none)
        }
    }
}

public enum TLAPrefixOperator: String, CaseIterable, Sendable {
    case not = "~"
    case negate = "-"
    case always = "[]"
    case eventually = "<>"
    case enabled = "ENABLED"
    case unchanged = "UNCHANGED"
    case powerSet = "SUBSET"
    case bigUnion = "UNION"
    case domain = "DOMAIN"

    var precedence: TLAPrecedence {
        switch self {
        case .not: TLAPrecedence(40, 40, .left)
        case .negate: TLAPrecedence(120, 120, .none)
        case .always, .eventually, .enabled, .unchanged: TLAPrecedence(40, 150, .none)
        // SANY changed these three in November 2026 (tlaplus 417491ec7): SUBSET and UNION from
        // 10-13 to 8-8, DOMAIN from 10-13 to 9-9, as "Specifying Systems" documents them.
        // TLAPlusSyntax follows the new numbers; the TLC release this package pins for
        // comparison still has the old ones and rejects `SUBSET a + b`. The range here spans
        // both, so the text is bracketed wherever the two differ and parses the same in either.
        case .powerSet, .bigUnion: TLAPrecedence(80, 130, .none)
        case .domain: TLAPrecedence(90, 130, .none)
        }
    }

    /// A keyword operator needs a space before its operand; a symbol does not.
    var isKeyword: Bool { rawValue.first?.isLetter == true }
}

/// SANY's precedence range and associativity for one operator.
struct TLAPrecedence: Equatable, Sendable {
    enum Associativity: Sendable { case none, left }

    let low: Int
    let high: Int
    let associativity: Associativity

    init(_ low: Int, _ high: Int, _ associativity: Associativity) {
        self.low = low
        self.high = high
        self.associativity = associativity
    }

    /// `x'`.
    static let prime = TLAPrecedence(150, 150, .none)
    /// `f[x]`.
    static let functionApplication = TLAPrecedence(160, 160, .left)
    /// `r.field`.
    static let fieldAccess = TLAPrecedence(170, 170, .left)
}
