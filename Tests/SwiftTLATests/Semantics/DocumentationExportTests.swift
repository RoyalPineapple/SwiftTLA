import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// Use the actual external package sources, including the examples compiled by the guide tests.
struct DocumentationExportTests {
    private func source(_ name: String, test: Bool = false) throws -> String {
        let directory = test ? "Tests/GeneratedMachineDocumentationTests" : "Sources/GeneratedMachineDocumentation"
        let path = "Tests/Fixtures/GeneratedMachineDocumentation/\(directory)/\(name).swift"
        return try String(contentsOf: packageRoot().appendingPathComponent(path), encoding: .utf8)
    }

    private func export(_ text: String, _ name: String) throws -> ExportedModule {
        try checkedModel(source: text, declaration: name).exported()
    }

    @Test func independentWriteBesideAlgorithm() throws {
        let module = try export(#"""
            @TLAModel
            struct IndependentWrite {
                private(set) var value = 0
                @Action mutating func copy() { value = 3 }
                @Process private static func control() async throws { try await resetThenCopy() }
                @Step private mutating func resetThenCopy() { value = 4 }
            }
            """#, "IndependentWrite")
        let copy = try #require(module.tla.components(separatedBy: "\n\n").first { $0.hasPrefix("copy ==") })
        #expect(copy.contains("value' = 3"))
        #expect(copy.contains("UNCHANGED position"))
    }

    @Test func explicitOrderedFieldCopyModel() throws {
        let expected = try export(#"""
            @TLAModel
            struct OrderedFieldCopyModel {
                private(set) var x = 2
                private(set) var y = 3
                private(set) var z = 4
                @Action mutating func copy() { y = x; x = z; z = y }
                @Action mutating func copyThenReset() { x = 7; y = x; x = 0 }
                @Action mutating func resetThenCopy() { x = 7; x = 0; y = x }
                @Action mutating func accumulate() { y = y + 3; x = x + y }
                @Action mutating func overflow() { x = 9_223_372_036_854_775_807; x = x + y }
            }
            """#, "OrderedFieldCopyModel")
        let actual = try export(source("OrderedFieldCopyModel", test: true), "OrderedFieldCopyModel")
        #expect(actual.tla == expected.tla)
        #expect(actual.configuration == expected.configuration)
    }

    @Test func explicitSequentialCounter() throws {
        let expected = try export(#"""
            @TLAModel
            struct SequentialCounter {
                private(set) var value = 0
                @TLAName("counter") @Process private static func count() async throws { try await advance() }
                @Step private mutating func advance() throws { try #when(value < 5); value = value + 1 }
            }
            """#, "SequentialCounter")
        let actual = try export(source("SequentialCounter", test: false), "SequentialCounter")
        #expect(actual.tla == expected.tla)
        #expect(actual.configuration == expected.configuration)
    }

    @Test func explicitHourRangeFixture() throws {
        let expected = try export(#"""
            @TLAModel
            struct HourRangeFixture {
                private(set) var hour: Int = -1
                @Process private static func clock() async throws { while true { try await tick() } }
                @Step private mutating func tick() { hour = hour + 1 }
                @TLAName("ValidHour") @Invariant var validHour: Bool { hour >= 0 && hour <= 23 }
            }
            """#, "HourRangeFixture")
        let actual = try export(source("HourRangeFixture", test: true), "HourRangeFixture")
        let range = #"ValidHour == hour \in 0..23"#
        let bounds = #"ValidHour == hour >= 0 /\ hour <= 23"#
        #expect(actual.tla.contains(range))
        #expect(expected.tla.contains(bounds))
        #expect(actual.tla.replacingOccurrences(of: range, with: bounds) == expected.tla)
        #expect(actual.configuration == expected.configuration)
    }

    @Test func generatedExportMatchesGuide() throws {
        let module = try export(source("BoundedCounter"), "BoundedCounter")
        #expect(module.tla.hasPrefix("---- MODULE BoundedCounter ----"))
        #expect(module.configuration.contains("SPECIFICATION Spec"))
    }

    @Test func clockExportsValidTime() throws {
        let clock = try export(source("READMEClockModel"), "ClockModel")
        let predicate = #"validTime == hour \in 0..23 /\ minute \in 0..59 /\ second \in 0..59"#
        #expect(clock.tla.split(separator: "\n").filter { $0.hasPrefix("validTime ==") } == [Substring(predicate)])
        let checks = clock.configuration.split(separator: "\n").filter { $0.hasPrefix("INVARIANT ") }
        #expect(checks == ["INVARIANT validTime", "INVARIANT TypeOK"])
        Attachment.record(Array(clock.tla.utf8), named: "Clock.tla")
        Attachment.record(Array(clock.configuration.utf8), named: "Clock.cfg")
    }

    @Test func submissionModel() throws {
        let model = try export(source("AuthoredActionPayloadFixture", test: true), "SubmissionModel")
        #expect(model.tla.contains("Submit("))
        Attachment.record(Array(model.tla.utf8), named: "SubmissionModel.tla")
        Attachment.record(Array(model.configuration.utf8), named: "SubmissionModel.cfg")
    }

    @Test("Declaration and initializer choices give the same independent three-start Init")
    func initialDomainSourceFormsAgree() throws {
        let source = try source("PreferredLevelStart")
        let field = "var level: Int = #anyOf(0...2)"
        try #require(source.contains(field))
        let initializer = source.replacingOccurrences(of: field,
            with: "var level: Int\n    init() { level = #anyOf(0...2) }")
        let bundles = try [source, initializer].map {
            try export($0, "PreferredLevelStart")
        }
        #expect(bundles[0] == bundles[1])

        let lines = bundles[0].tla.split(separator: "\n", omittingEmptySubsequences: false)
        let start = try #require(lines.firstIndex { $0.hasPrefix("Init ==") })
        let predicate = lines[start...].prefix { !$0.isEmpty }.joined(separator: "\n")
        #expect(predicate.contains("Level \\in 0..2"))
        #expect(predicate.contains("enabled = FALSE"))
        #expect(!predicate.contains("Level = 1"))
        #expect(!predicate.contains("enabled = TRUE"))
    }

    @Test("A declaration and an initializer cannot both set the same field", arguments: ["0...2", "1...2"])
    func rejectsOverlappingInitialDomains(domain: String) throws {
        let source = try source("PreferredLevelStart")
        let field = "var level: Int = #anyOf(0...2)"
        try #require(source.contains(field))
        let conflicting = source.replacingOccurrences(of: field,
            with: "\(field)\n    init() { level = #anyOf(\(domain)) }")
        let result = Gate.check(source: conflicting, file: "PreferredLevelStart.swift")
        #expect(result.diagnostics.contains { $0.message == "`level` is not a state property that still needs its starting value." })
    }
}
