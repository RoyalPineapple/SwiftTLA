import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct DomainGateTests {
    private func checked(_ source: String) throws -> Model {
        let result = Gate.check(source: source, file: "Domains.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first)
    }

    @Test func aQualifiedParameterDomainBindsTheSameWayOnActionsAndProcesses() throws {
        let model = try checked(#"""
            @TLAModel struct Work {
                private(set) var value = 0
                let members: Set<Int>
                @Action mutating func record(@SwiftTLA.In(\Self.members) by amount: Int) { value = amount }
                @Process private static func run(@SwiftTLA.In(\Work.members) id: Int) async throws {
                    try await set(id)
                }
                @Step private mutating func set(_ id: Int) { value = id }
            }
            """#)
        let action = try #require(model.actions.first { $0.name.swift == "record" }?.parameters.first)
        let family = try #require(model.processes.first?.family)
        #expect(action.name.swift == "amount")
        #expect(family.name.swift == "id")
        for parameter in [action, family] {
            guard case .members(let values) = parameter.domain, case .setting(let member) = values.kind else {
                Issue.record("Expected the configured members")
                return
            }
            #expect(model.settings[member.index].name.swift == "members")
        }
    }

    @Test func aKeyPathDomainNamesTheModelPropertyEvenWhenAParameterSharesItsName() throws {
        let model = try checked(#"""
            @TLAModel struct Picker {
                private(set) var picked = 0
                let choices: Set<Set<Int>>
                let limits: Set<Int>
                @Action mutating func pick(@In(\Self.choices) limits: Set<Int>, @In(\Self.limits) x: Int) { picked = x }
            }
            """#)
        let parameters = try #require(model.actions.first { $0.name.swift == "pick" }?.parameters)
        try #require(parameters.count == 2)
        guard case .members(let values) = parameters[1].domain, case .setting(let member) = values.kind else {
            Issue.record("Expected the model's limits, found \(parameters[1].domain)")
            return
        }
        #expect(model.settings[member.index].name.swift == "limits")
    }

    @Test(arguments: [
        ("@In(0...1) @In(3...4) value: Int", "A parameter takes one attribute"),
        ("@In(0...1) value: Int = 0", "Name each parameter"),
        ("@In(0...1) value: Int...", "Name each parameter"),
        (#"@In(\Other.members) value: Int"#, "Name a property of this model")
    ])
    func invalidInputsAreRefusedOnActionsAndProcesses(input: String, reason: String) {
        for method in ["@Action mutating func select(\(input)) { count = value }",
                       "@Process private static func run(\(input)) async throws { try await put(value) }\n"
                        + "@Step private mutating func put(_ member: Int) { count = member }"] {
            let source = """
                @TLAModel struct Work {
                    private(set) var count = 0
                    let members: Set<Int>
                    \(method)
                }
                """
            let result = Gate.check(source: source, file: "Work.swift")
            #expect(result.models.isEmpty)
            #expect(result.diagnostics.contains { $0.message.contains(reason) }, "\(result.diagnostics)")
        }
    }

    @Test func mathematicalIntegersCanBeWrittenButNotEnumerated() throws {
        let model = try checked("""
            @TLAModel struct Mathematical {
                private(set) var value: Int = #anyOf(Int.all)
            }
            """)
        let exported = try model.exported()
        #expect(exported.tla.contains("value \\in Int"))
        #expect(exported.configuration.contains("unbounded"))
        #expect(throws: ExportedConfiguration.SelectionError.unboundedInitialDomain) {
            _ = try exported.checks.selecting([], checkDeadlock: false)
        }
    }

    @Test func nestedMapChoicesPreserveFixedKeysAndTheDeclaredElementType() throws {
        let source = """
            @TLAModel struct Grid {
                enum Flag: CaseIterable { case off, on }
                private(set) var marks: TotalMap<Int, TotalMap<Int, Flag>> =
                    #anyOf(TotalMap.all(from: [0, 1], to: TotalMap.all(from: [1], to: [.off, .on])))
                @Action mutating func clear() { marks[0][1] = .off }
            }
            """
        let model = try checked(source)
        let field = try #require(model.fields.first)
        guard case .totalMap(.int, .totalMap(.int, .enumeration(let flag))) = field.type else {
            Issue.record("Expected a grid of fixed-domain maps.")
            return
        }
        #expect(flag.name == "Flag")
        let tla = try model.exported().tla
        #expect(tla.contains("marks \\in [{0, 1} -> [{1} -> {off, on}]]"))
        #expect(tla.contains("0 \\in DOMAIN marks"))
        #expect(tla.contains("1 \\in DOMAIN marks[0]"))
    }

    @Test func emptyKeysStillGiveOneMapWhenThereAreNoValues() throws {
        let source = """
            @TLAModel struct Empty {
                private(set) var table = #anyOf(SwiftTLA.TotalMap<Int, Bool>.all(from: [], to: []))
            }
            """
        let model = try checked(source)
        #expect(model.fields.first?.type == .totalMap(.int, .bool))
        #expect(try model.exported().tla.contains("table \\in [{} -> {}]"))
    }

    @Test func requestedLengthsAndRepetitionsSurviveSortedAndUnsortedChoices() throws {
        let source = """
            @TLAModel struct Lists {
                private(set) var flags: [Bool] = #anyOf(Array.all(of: [false, true], counts: [0, 2]))
                private(set) var numbers: [Int] = #anyOf(Array.allSorted(of: [1, 2], counts: 1...3))
                @Invariant var valid: Bool { Array.all(of: [false, true]).contains(flags) }
            }
            """
        let tla = try checked(source).exported().tla
        #expect(tla.contains("flags \\in SwiftArrays({FALSE, TRUE}, {0, 2})"))
        #expect(tla.contains("numbers \\in SwiftSortedArrays({1, 2}, 1..3)"))
        #expect(tla.contains("UNION {[(1..n) -> a] : n \\in b}"))
        #expect(tla.contains("\\A i \\in 2..n : s[i - 1] <= s[i]"))
        #expect(tla.contains("flags \\in Seq({FALSE, TRUE})"))
    }

    @Test func negativeLengthsAreNotSilentlyTurnedIntoEmptyArrays() throws {
        let source = """
            @TLAModel struct Sizes {
                private(set) var numbers = #anyOf(Array.all(of: [1], counts: [-1, 0]))
                @Action mutating func replace(@In(-1...1) size: Int) throws {
                    let choice = try #oneOf(Array.allSorted(of: [1], counts: [size]))
                    numbers = choice
                }
            }
            """
        let tla = try checked(source).exported().tla
        #expect(tla.contains("ASSUME {-1, 0} \\subseteq Nat"))
        #expect(tla.contains("replace_defined =="))
        #expect(tla.contains("{size} \\subseteq Nat"))
    }

    @Test func onlyAnEmptyAlphabetHasAnEnumerableUnboundedDomain() throws {
        let source = """
            @TLAModel struct Unbounded {
                private(set) var letters: [String] = #anyOf(Array.all(of: []))
                @Invariant var valid: Bool { Array<String>.all(of: ["a", "b"]).contains(letters) }
            }
            """
        let tla = try checked(source).exported().tla
        #expect(tla.contains("letters \\in {<<>>}"))
        #expect(tla.contains("letters \\in Seq({\"a\", \"b\"})"))
        #expect(!tla.contains("SwiftArrays"))
    }

    @Test func symbolicSequencesAreAvailableForProofsButNeverSelectedForGraphSearch() throws {
        let model = try checked("""
            @TLAModel struct Input {
                let alphabet: Set<Int>
                private(set) var letters: [Int]
                init(alphabet: Set<Int>) {
                    self.alphabet = alphabet
                    letters = #anyOf(Array.all(of: alphabet))
                }
            }
            """)
        let module = try model.exported()
        #expect(model.hasUnboundedInitialDomain)
        #expect(module.tla.contains("letters \\in Seq(alphabet)"))
        #expect(!module.configuration.contains("SPECIFICATION"))
        #expect(module.configuration.contains("unbounded"))
        #expect(throws: ExportedConfiguration.SelectionError.unboundedInitialDomain) {
            _ = try module.checks.selecting([], checkDeadlock: false)
        }
    }

    @Test func wordChoicesStartAtZeroAndIncludeEveryLengthUpToTheLimit() throws {
        let model = try checked("""
            @TLAModel struct Words {
                private(set) var word: [Int: Int] = #anyOf(ZSequences.words(over: [2, 4], maximumLength: 3))
                private(set) var absent: [Int: Bool] = #anyOf(ZSequences.words(over: [], maximumLength: -1))
            }
            """)
        let tla = try model.exported().tla
        #expect(tla.contains("word \\in SwiftWords({2, 4}, 3)"))
        #expect(tla.contains("absent \\in SwiftWords({}, -1)"))
        #expect(tla.contains("0..(n - 1)") || tla.contains("0..n - 1"))
        #expect(tla.contains("n \\in 0..b"))
    }

    @Test func zeroBasedOperatorsUseTheLinkedSwiftLibrary() throws {
        let model = try checked("""
            @TLAModel struct Rotated {
                private(set) var word: [Int: Int] = #anyOf(ZSequences.words(over: 0..<2, maximumLength: 3))
                @Invariant var identity: Bool {
                    let original = ZeroBasedSequence<Int>(uniqueKeysWithValues: word.keys.map { key in (key, word[key]!) })
                    let rotated = ZeroBasedSequenceOperators.rotation(of: original, leftBy: 0)
                    return ZeroBasedSequenceOperators.lexicographicallyPrecedesOrEquals(original, rotated)
                }
            }
            """)
        let tla = try model.exported().tla
        #expect(tla.contains("ZeroBasedSequenceOperators_rotation"))
        #expect(tla.contains("ZeroBasedSequenceOperators_isLexLeq"))
        #expect(tla.contains("SwiftWords"))
    }

    @Test func settingDomainsBecomeAssumptionsEvenWhenAValueIsSupplied() throws {
        let source = """
            @TLAModel struct Configured {
                @In(1...100) @TLAName("Limit") let limit: Int
                @In([false, true]) let running: Bool
                let unrestricted: Int
                private(set) var value = 0
            }
            """
        let result = Gate.check(source: source, file: "Configured.swift", values: ["limit": "101"])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let module = try model.exported()
        #expect(module.tla.contains("ASSUME Limit \\in 1..100"))
        #expect(module.tla.contains("ASSUME running \\in {FALSE, TRUE}"))
        #expect(!module.tla.contains("ASSUME unrestricted"))
        #expect(module.configuration.contains("CONSTANT Limit = 101"))
    }

    @Test(arguments: ["0...current", "[true, false]", "1"])
    func aSettingNeedsAConstantDomainOfTheRightType(_ expression: String) {
        let source = """
            @TLAModel struct BadDomain {
                private(set) var current = 2
                @In(\(expression)) let limit: Int
            }
            """
        let result = Gate.check(source: source, file: "BadDomain.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    @Test func unboundedInitialEnumerationExplainsHowToBoundIt() throws {
        let source = """
            @TLAModel struct SumSequence {
                private(set) var values: [Int] = #anyOf(Array.all(of: [0, 1]))
            }
            """
        let exported = try checked(source).exported()
        #expect(exported.tla.contains("values \\in Seq({0, 1})"))
        #expect(exported.configuration.contains("TLC cannot enumerate"))
        #expect(exported.configuration.contains("counts:"))
        #expect(!exported.configuration.contains("SPECIFICATION"))
        #expect(throws: ExportedConfiguration.SelectionError.unboundedInitialDomain) {
            _ = try exported.checks.selecting([], checkDeadlock: false)
        }
    }

    @Test(arguments: [
        "TotalMap<Int, Bool>.all(from: [false], to: [true])",
        "TotalMap<Int, Bool>.all(from: [1], to: [2])",
        "TotalMap.all(keys: [1], to: [2])",
        "Array.all(of: [1], counts: [true])",
        "Array.allSorted(of: [true], counts: [0])",
        "Array<Int>.all(of: [true], counts: [1])",
        "Array.all(of: [1]).count",
        "Array.all(of: [1]).contains([false])"
    ])
    func unsupportedDomainsAreRejected(expression: String) {
        let source = "@TLAModel struct Invalid { private(set) var value = \(expression) }"
        let result = Gate.check(source: source, file: "Invalid.swift")
        #expect(!result.diagnostics.isEmpty)
        #expect(result.models.isEmpty)
    }
}
