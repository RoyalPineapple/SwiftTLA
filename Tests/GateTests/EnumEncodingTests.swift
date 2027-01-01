import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct EnumEncodingTests {
    @Test func modelValuesAndStringsWithTheSameSpellingRemainDistinct() throws {
        let source = """
            @TLAModel struct Encoded {
                enum Value: String, CaseIterable {
                    case symbol = "busy"
                    case text
                    static var defaultValue: Self { .symbol }
                    var tlaValue: TLAValue {
                        switch self {
                        case .symbol: .constant(rawValue)
                        case .text: .string("busy")
                        }
                    }
                    init?(formalValue: TLAValue) {
                        guard let match = Self.allCases.first(where: { $0.tlaValue == formalValue }) else { return nil }
                        self = match
                    }
                }
                enum Token: CaseIterable {
                    @TLAName("busy") case engaged
                }
                let allowed: Set<Value>
                @Symmetry var symbols: Set<Value> { allowed }
                private(set) var chosen: Value = .symbol
                private(set) var token: Token = .engaged
                @Action mutating func busy() { chosen = .text }
                @Invariant var valid: Bool { chosen.rawValue == "text" || chosen == .symbol }
            }
            """
        let result = Gate.check(source: source, file: "Encoded.swift", values: ["allowed": "[.symbol, .text]"])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        let symbols = try #require(TLAName("symbols"))
        #expect(throws: ExportedConfiguration.SelectionError.primitiveSymmetry(symbols)) {
            try module.checks.selecting([], checkDeadlock: false, symmetry: symbols)
        }
        let onlySymbols = Gate.check(source: source, file: "Encoded.swift", values: ["allowed": "[.symbol]"])
        let supported = try #require(onlySymbols.models.first).exported()
        #expect(try supported.checks.selecting([], checkDeadlock: false, symmetry: symbols).contains("SYMMETRY symbols"))
        #expect(module.configuration.split(separator: "\n").filter { $0.hasSuffix(" = busy") }.count == 1)
        #expect(module.configuration.contains("CONSTANT busy_ = busy"))
        #expect(module.configuration.contains("CONSTANT allowed = {busy, \"busy\"}"))
        #expect(module.tla.contains("chosen = busy_"))
        #expect(module.tla.contains("token = busy_"))
        #expect(module.tla.contains("chosen' = \"busy\""))
        #expect(module.tla.contains("chosen \\in {busy_, \"busy\"}"))
        #expect(module.tla.contains("IF chosen = \"busy\" THEN \"text\""))
    }

    @Test func anExplicitFiniteDomainHasOneDictionaryEntryPerCase() throws {
        let result = Gate.check(source: """
            @TLAModel struct Population {
                enum Member: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
                    case m0, m1
                    static let finiteValues = allCases
                    var tlaValue: TLAValue { .constant(rawValue) }
                    init?(formalValue: TLAValue) {
                        guard case .constant(let name) = formalValue else { return nil }
                        self.init(rawValue: name)
                    }
                }
                private(set) var chosen: [Member: Int] = Dictionary(uniqueKeysWithValues: Member.allCases.map { member in (member, 0) })
                @Action mutating func choose(member: Member) { chosen[member] = 1 }
            }
            """, file: "Population.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.configuration.contains("CONSTANT m0 = m0\nCONSTANT m1 = m1"))
        #expect(module.tla.contains("chosen = [member \\in {m0, m1} |-> 0]"))
        #expect(module.tla.contains("\\E member \\in {m0, m1} : choose(member)"))
    }

    @Test func explicitAndImplicitIntegerCasesRetainTheirValues() throws {
        let result = Gate.check(source: """
            @TLAModel struct Numbered {
                enum Phase: Int, CaseIterable {
                    case before = -2, previous, current, after = 4
                }
                private(set) var phase: Phase = .previous
                @Action mutating func move(to: Phase) { phase = to }
                @Invariant var inRange: Bool { phase.rawValue < 5 }
            }
            """, file: "Numbered.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains("EXTENDS Integers"))
        #expect(module.tla.contains("Init == phase = -1"))
        #expect(module.tla.contains("\\E to \\in {-2, -1, 0, 4} : move(to)"))
        #expect(module.tla.contains("IF phase = -1 THEN -1"))
        #expect(module.tla.contains("TypeOK == phase \\in {-2, -1, 0, 4}"))
    }

    @Test func aFormalConstantNamedNoneIsDistinctFromNil() throws {
        let result = Gate.check(source: """
            @TLAModel struct Reserved {
                enum Marker: CaseIterable {
                    @TLAName("None") case vacant
                }
                @TLAName("None") let missing: Marker
                private(set) var chosen: Marker? = nil
                @Action mutating func fill() { chosen = .vacant }
                @Invariant var valid: Bool { chosen == nil || chosen! == missing }
            }
            """, file: "Reserved.swift", values: ["missing": ".vacant"])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.configuration.contains("CONSTANT None__ = None__\nCONSTANT None_ = None\nCONSTANT None = None"))
        #expect(module.tla.contains("Init == chosen = None__"))
        #expect(module.tla.contains("fill == chosen' = None_"))
        #expect(module.tla.contains("valid == IF chosen = None__ THEN TRUE ELSE chosen = None"))
        #expect(module.tla.contains("TypeOK == chosen \\in {None_} \\union {None__}"))
    }

    @Test(arguments: [
        "case a = 0, b = 0", "case a = 2147483647, b", "case a = -2147483648", "case a = dynamic()",
        "case a = 0\nvar tlaValue: TLAValue { .int(rawValue + 1) }"
    ])
    func invalidIntegerCasesAreRefused(_ members: String) {
        let result = Gate.check(source: """
            @TLAModel struct BadNumber {
                enum Number: Int, CaseIterable {
                    \(members)
                }
                private(set) var number: Number = .a
                @Action mutating func clear() { number = .a }
            }
            """, file: "BadNumber.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.first?.message.contains("integer") == true)
    }

    @Test(arguments: [
        "var tlaValue: TLAValue { .constant(dynamic()) }",
        "var tlaValue: TLAValue { switch self { case .a: .string(rawValue) } }",
        "var tlaValue: TLAValue { switch self { case .a: .constant(\"x\")\ncase .b: .constant(\"x\") } }",
        "var tlaValue: TLAValue { switch self { case .a: .constant(\"x y\")\ncase .b: .string(rawValue) } }",
        "var tlaValue: TLAValue { .constant(rawValue) }\ninit?(formalValue: TLAValue) { self = .a }",
        "static var defaultValue: Self { arbitrary() }",
        "static let finiteValues = [Self.a]"
    ])
    func unsupportedEncodingIsRefused(_ members: String) {
        let result = Gate.check(source: """
            @TLAModel struct Rejected {
                enum Value: String, CaseIterable {
                    case a, b
                    \(members)
                }
                private(set) var value: Value = .a
                @Action mutating func advance() { value = .b }
            }
            """, file: "Rejected.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.first?.message.contains("not in the subset") == false)
    }
}

extension EnumEncodingTests {
    @Test func anEmptyOutputCarriesTheDeclaredStringSentinel() throws {
        let model = try CheckedOutputTLCTests().sender("EmptySender")
        let module = try model.exported()
        #expect(module.tla.contains("status |-> \"none\""))
        #expect(!module.configuration.contains("CONSTANT None"))
    }

    @Test func optionalLookupsRespectEachEnumsNilEncoding() throws {
        let result = Gate.check(source: """
            @TLAModel struct Statuses {
                enum Status: String, NoneEncodedOptionalElement { case ready }
                private(set) var current: Status? = nil
                private(set) var previous: Int? = nil
                private(set) var entries: [Int: Status] = [1: .ready]
                @Action mutating func read() { current = entries[0] }
                @Invariant var valid: Bool { current == nil || current! == .ready }
            }
            """, file: "Statuses.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let tla = try #require(result.models.first).exported().tla
        #expect(tla.contains("current = \"none\""))
        #expect(tla.contains("previous = None"))
        #expect(tla.contains("THEN entries[0] ELSE \"none\""))
        #expect(tla.contains("current /= \"none\""))
        #expect(tla.contains("current \\in {\"ready\"} \\union {\"none\"}"))
    }

    @Test(arguments: [
        "case empty = \"none\"",
        "case empty\nvar tlaValue: TLAValue { switch self { case .empty: .string(\"none\") } }"
    ])
    func stringNilCannotAlsoNameAPresentCase(_ members: String) {
        let result = Gate.check(source: """
            @TLAModel struct Invalid {
                enum Status: String, NoneEncodedOptionalElement { \(members) }
                private(set) var current: Status? = nil
            }
            """, file: "Invalid.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("reserved for nil") })
    }
}

extension EnumEncodingTests {
    @Test(arguments: [
        "static let finiteValues = allCases",
        "static let finiteValues: [Self] = [.on, .off, .alias]",
        "static let finiteValues: [Self] = [.alias, .off]",
        "static let finiteValues: [Self] = [.on]",
        "static let finiteValues: [Self] = [.on, .off]\nvar tlaValue: TLAValue { .string(rawValue) }"
    ])
    func rawStringAliasesNeedOneCanonicalRepresentative(_ members: String) {
        let result = Gate.check(source: #"""
            @TLAModel struct Light {
                enum Mode: String, CaseIterable, FiniteTLAValueDomain {
                    case on = "e\u{301}", off, alias = "é"
                    static var defaultValue: Self { .on }
                    \#(members)
                }
                private(set) var mode: Mode = .on
                @Action mutating func stop() { mode = .off }
            }
            """#, file: "Light.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    @Test(arguments: ["static let finiteValues = [Self.a]", "static var defaultValue: Self { dynamic() }",
        "var tlaValue: TLAValue { .int(rawValue + 1) }"])
    func integerEnumMetadataCannotChangeItsValues(_ members: String) {
        let result = Gate.check(source: """
            @TLAModel struct Numbers {
                enum Number: Int, CaseIterable, FiniteTLAValueDomain {
                    case a, b
                    \(members)
                }
                private(set) var number: Number = .a
                @Action mutating func next() { number = .b }
            }
            """, file: "Numbers.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }
}

extension EnumEncodingTests {
    @Test func explicitDomainsKeepTheNativeIntegerAndCanonicalStringCases() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ParityTests/EnumDomainFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let integer = try #require(result.models.first { $0.name.swift == "IntEnumToggleModel" })
        let string = try #require(result.models.first { $0.name.swift == "StringEnumToggleModel" })
        guard case .enumeration(let mode) = integer.fields[0].type,
              case .enumeration(let status) = string.fields[0].type else {
            Issue.record("The stored values must remain enums")
            return
        }
        #expect(mode.cases.map(\.text) == ["0", "1"])
        #expect(status.cases.map(\.name) == ["on", "off"])
        #expect(status.cases[0].text.utf8.elementsEqual("é".utf8))
        // `alias` spells `on` a second way: Swift tells them apart, TLA+ does not, so the type says it aliases.
        #expect(status.hasAliasedCases)
        #expect(!mode.hasAliasedCases)
    }
}

extension EnumEncodingTests {
    /// Swift tells `on` and `alias` apart, TLA+ does not, so the enum is refused where the second spelling is written.
    @Test func anEnumWithAliasedCasesIsRefusedAtTheAlias() {
        let source = """
            @TLAModel struct Marks {
                enum Status: String { case on = "e\\u{301}", off, alias = "é" }
                private(set) var seen: Set<Status> = []
                @Action mutating func see(status: Status) { seen.insert(status) }
            }
            """
        let result = Gate.check(source: source, file: "Marks.swift")
        #expect(result.models.isEmpty)
        let first = result.diagnostics.first
        #expect(first?.rule == .caseSpelling && first?.line == 2, "\(result.diagnostics)")
    }
}
