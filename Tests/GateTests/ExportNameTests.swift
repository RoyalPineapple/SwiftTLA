import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct ExportNameTests {
    @Test(arguments: ["TRUE", "WF_step", "_1", "CASE", "not a name"])
    func anInvalidExactActionNameIsNotRewritten(_ spelling: String) throws {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                private(set) var count = 0
                @TLAName("\(spelling)") @Action mutating func step() { count = 1 }
            }
            """, file: "Counter.swift")
        if let model = result.models.first {
            #expect(throws: ExportDefect.self) { try model.exported() }
        } else {
            #expect(!result.diagnostics.isEmpty)
        }
    }

    @Test func anExactStateNameCannotDisplaceAnotherAuthoredField() throws {
        let result = Gate.check(source: """
            @TLAModel struct Publisher {
                private(set) var published = -1
                @TLAName("published") private(set) var nextSequence = 0
            }
            """, file: "Publisher.swift")
        let model = try #require(result.models.first)
        #expect(throws: ExportDefect.self) { try model.exported() }
    }

    @Test func aProcessPositionYieldsToTheExplicitStateName() throws {
        let result = Gate.check(source: """
            @TLAModel struct Cursor {
                @TLAName("position") private(set) var cursor = 0
                private(set) var position2 = 2
                @Process private static func run() async throws { try await move() }
                @Step private mutating func move() { cursor = position2 }
            }
            """, file: "Cursor.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains("VARIABLES position, position2, position3"))
        #expect(module.tla.contains("position' = position2"))
        #expect(module.tla.contains("position3' = \"finished\""))
    }

    @Test func anImplicitFieldMovesAsideForAnExplicitAction() throws {
        let result = Gate.check(source: """
            @TLAModel struct Numbering {
                private(set) var number = 0
                private(set) var number2 = 2
                @TLAName("number") @Action mutating func numberNode() { number = number2 }
                @Invariant var valid: Bool { number <= number2 }
            }
            """, file: "Numbering.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains("number3' = number2"))
        #expect(module.tla.contains("valid == number3 <= number2"))
        let table = try #require(JSONSerialization.jsonObject(with: Data(module.names.utf8)) as? [String: Any])
        #expect(table["variables"] as? [String: String] == ["number3": "number", "number2": "number2"])
        #expect(table["actions"] as? [String: String] == ["number": "numberNode"])
    }

    @Test func anOverloadedHelperKeepsItsOwnDefinitionAndDoesNotHideTheAction() throws {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                private(set) var count = 0
                private(set) var add__defined = 2
                static func add(_ value: Int) -> Int { value + 1 }
                @Action mutating func add() { count = Self.add(count) }
            }
            """, file: "Counter.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains("add__(value) == value + 1"))
        #expect(module.tla.contains("count' = add__(count)"))
        #expect(module.tla.contains("add__defined = 2"))
        #expect(module.identifiers.actions.map { $0.key.text } == ["add"])
    }

    @Test func anExplicitHelperAndActionCannotShareAName() throws {
        let result = Gate.check(source: """
            @TLAModel struct Conflict {
                private(set) var count = 0
                @TLAName("change") static func increment(_ value: Int) -> Int { value + 1 }
                @TLAName("change") @Action mutating func add() { count = Self.increment(count) }
            }
            """, file: "Conflict.swift")
        let model = try #require(result.models.first)
        #expect(throws: ExportDefect.self) { try model.exported() }
    }

    @Test func twoExplicitNamesCannotDisplaceEachOther() throws {
        let result = Gate.check(source: """
            @TLAModel struct Duplicate {
                @TLAName("number") private(set) var position = 0
                @TLAName("number") @Action mutating func numberNode() { position = 1 }
            }
            """, file: "Duplicate.swift")
        let model = try #require(result.models.first)
        #expect(throws: ExportDefect.self) { try model.exported() }
    }
}

extension ExportNameTests {
    @Test func propertiesAndFieldsUseTheNativeMachineSpellingAfterEscaping() throws {
        let result = Gate.check(source: """
            @TLAModel struct Names {
                private(set) var WF_total = 0
                private(set) var _WF_total = 2
                @Action mutating func reset() { WF_total = _WF_total }
                @TLAName("SF_valid") @Invariant var valid: Bool { WF_total <= _WF_total }
                @Temporal var Spec: TemporalProperty { .eventually(WF_total == 2) }
            }
            """, file: "Names.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains("reset ==\n    /\\ _WF_total__2' = _WF_total"))
        #expect(module.tla.contains("_SF_valid == _WF_total__2 <= _WF_total"))
        #expect(module.configuration.contains("INVARIANT _SF_valid"))
        #expect(module.configuration.contains("PROPERTY Spec__2"))
        #expect(module.configuration.hasPrefix("SPECIFICATION Spec\n"))
    }

    @Test(arguments: ["Init", "vars", "WF_counter", "IF", "TRUE"])
    func anUnavailableExactFieldNameCannotBeChangedToAnotherSpelling(name: String) throws {
        let result = Gate.check(source: """
            @TLAModel struct Exact {
                @TLAName("\(name)") private(set) var x = 0
                @Action mutating func reset() { x = 0 }
            }
            """, file: "Exact.swift")
        let model = try #require(result.models.first)
        #expect(throws: ExportDefect.self) { try model.exported() }
    }
}

extension ExportNameTests {
    @Test func aReservedBinderDoesNotCaptureAFieldOrAnotherEscapedBinder() throws {
        let result = Gate.check(source: """
            @TLAModel struct Collision {
                private(set) var _CASE = 0
                @Action mutating func add(@In(0...1) CASE: Int) { _CASE += CASE }
                @Invariant var safe: Bool {
                    Set([0, 1]).allSatisfy { CASE in Set([2, 3]).allSatisfy { _CASE in CASE < _CASE } }
                }
            }
            """, file: "Collision.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains("add(_CASE4) == _CASE' = _CASE + _CASE4"))
        #expect(module.tla.contains("\\A _CASE3 \\in {0, 1} : \\A _CASE2 \\in {2, 3} : _CASE3 < _CASE2"))
    }
}
