import Foundation
import SwiftTLA
import SwiftTLACompiler
import Testing
import enum SwiftTLAGateCore.Gate
@testable import UpstreamParity

struct AuthoredReadIdentityTests {
    private static let model = "DistinctWriteReadModel"

    private struct Capture {
        let name: String
        let value: String
    }

    /// `z` reads `x` after the step writes 1 to it; `y` holds the argument, so a read of `y` in place of `x` gives a
    /// different `z` only when the argument is 2.
    private func compile() throws -> any GraphSpecification {
        let source = """
            @TLAModel
            struct \(Self.model) {
                private(set) var x = 0
                private(set) var y = 0
                private(set) var z = 0

                @Action mutating func copy(@In(1...2) other: Int) {
                    x = 1
                    y = other
                    z = x
                }
            }
            """
        return try CheckedGraphSpecification(result: Gate.check(source: source, file: "Copy.swift"), declaration: Self.model)
    }

    private func tlaCaptures(_ source: String, action: String) throws -> [Capture] {
        let module = try ConfiguredInt64.checkingModuleView(source)
        let definition = try #require(module.split(separator: "\n").first { $0.hasPrefix("\(action)(") })
        let lets = #/\bLET ([A-Za-z_][A-Za-z_0-9]*) == ([A-Za-z_0-9]+) IN\b/#
        let captures = definition.matches(of: lets).map { Capture(name: String($0.1), value: String($0.2)) }
        try #require(captures.count == 3)
        try #require(Set(captures.map(\.name)).count == 3)
        return captures
    }

    private func replaceRead(in source: String, from original: String, to changed: String) throws -> String {
        try #require(source.components(separatedBy: original).count == 2, "\(original)")
        return source.replacingOccurrences(of: original, with: changed)
    }

    private func checkTLARead(_ rendered: any GraphSpecification) throws -> String {
        let action = try #require(rendered.actions.first { $0.sourceName == "copy" }).emittedBaseName
        let original = rendered.tlaBundle.root.tla
        let captures = try tlaCaptures(original, action: action)
        #expect(captures[0].value == "1")
        #expect(captures[2].value == captures[0].name)
        let mutated = try replaceRead(in: original,
            from: "LET \(captures[2].name) == \(captures[0].name) IN",
            to: "LET \(captures[2].name) == \(captures[1].name) IN")
        let changed = try tlaCaptures(mutated, action: action)
        #expect(changed[2].value != changed[0].name)
        #expect(changed[2].value == changed[1].name)
        return mutated
    }

    @Test func lastReadUsesTheFirstPhysicalWrite() throws {
        let rendered = try compile()
        _ = try checkTLARead(rendered)
    }

    @Test(.enabled(if: pinnedTLCIsInstalled))
    func emittedActionAndReadSubstitutionAreDistinguishedByTLC() throws {
        let rendered = try compile()
        let bundle = rendered.tlaBundle
        let mutant = try checkTLARead(rendered)
        let actions = rendered.actions.filter { $0.sourceName == "copy" }
        try #require(actions.count == 2)
        func number(_ value: Int) -> String {
            bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(value) : String(value)
        }
        let probe = "DistinctWriteReadProbe"
        let source = """
            ---- MODULE \(probe) ----
            EXTENDS \(bundle.root.name), TLC
            ProbeNext == (z = \(number(0))) /\\ (\(actions.map(\.emittedInvocationName).joined(separator: " \\/ ")))
            Expected == (z = \(number(0))) \\/ (x = \(number(1)) /\\ z = \(number(1)) /\\ y \\in {\(number(1)), \(number(2))})
            ExpectedStates == TLCGet("stats").distinct = 3
            ====
            """
        let cfg = """
            INIT Init
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT Expected
            POSTCONDITION ExpectedStates
            """
        try #require(bundle.imports.isEmpty)
        for (root, changed) in [(bundle.root.tla, false), (mutant, true)] {
            let result = try pinnedTLCRun(modules: [(bundle.root.name, root), (probe, source)],
                root: probe, cfg: cfg, id: "sibling-read-\(changed)",
                dependencies: [.init(importingModule: probe, importedModule: bundle.root.name, structuralPath: [])])
            if changed {
                try #require(result.outcome == .safetyViolation, "\(result.output)")
                try #require(result.output.contains("Invariant Expected is violated"), "\(result.output)")
                print("Semantic probe · wrong-writer · TLC=safetyViolation")
            } else {
                try #require(result.outcome == .completed, "\(result.output)")
                print("Semantic probe · original-writer · TLC=completed")
            }
        }
    }
}
