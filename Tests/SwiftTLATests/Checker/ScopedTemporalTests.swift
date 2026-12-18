import Foundation
import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct ScopedTemporalTests {
    @Test("all temporal handle kinds retain scope and their typed property identity")
    func checksAllKinds() throws {
        let scenario = try #require(try ScopedTemporalClaims.scenarios().first)
        let run = try NativeScenarioRun(scenario, maximumStates: 20)
        try run.validateExpectations()
        let graph = try scenario.explore(maximumStates: 20)
        #expect(Set(graph.temporalResults.keys) == [.Bounded, .Started, .Recurs, .Settles, .Responds])
        #expect(graph.temporalResults.values.allSatisfy { $0.status == .satisfied })
        let rendered = try renderCorpusValidation(scenario)
        #expect(try rendered.plusCalBundle().root.cfg == rendered.tlaBundle.root.cfg)
        #expect(try normalizedMemberDefinition("Recurs", in: rendered.tlaBundle.tla)
            == "Recurs == (\\A _process \\in members : []<>(value = _process))")
        #expect(try normalizedMemberDefinition("Settles", in: rendered.tlaBundle.tla)
            == "Settles == (\\A _process \\in members : <>[]visited[_process])")
    }

    @Test("outer expectations retain an inner member's actionable counterexample")
    func checksExpectedFailure() throws {
        let scenario = try #require(try RecurringPopulation.scenarios().first { $0.name == "outsideCycle" })
        #expect(scenario.displayName == "Outside cycle")
        let run = try NativeScenarioRun(scenario, maximumStates: 20)
        try run.validateExpectations()
        #expect(scenario.expectations[.EachRecurs] == .violated)
        #expect(scenario.expectations[.EachVisits] == .satisfied)
        guard case .violated(let trace) = run.native.checks.properties["EachRecurs"] else {
            Issue.record("Expected the scoped temporal counterexample")
            return
        }
        try trace.validate(in: #require(run.native.graph).graph)
        #expect(trace.cycleStartIndex != nil)
    }

    @Test("unregistered, repeated, bare, and malformed temporal definitions fail compilation", arguments: 0..<5)
    func rejectsInvalidDefinition(variant: Int) throws {
        let definition = ["", "let claim = Eventually(true)\nclaim\nclaim", "let claim = Eventually()", "let claim = Eventually(true, false)", "let claim = Eventually(1)"][variant]
        let spec = ModelParser.parseSpecClosure(named: "Invalid", try parseSpecTestClosure("""
        {
            \(definition)
            let check = Validation(label: "Check") {}.expect(claim, .satisfied)
            check
        }
        """))
        #expect(throws: (any Error).self) {
            let compiled = try spec.compile()
            _ = try IRProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        }
    }

    @Test("Swift rejects temporal arity, predicate types, and undefined properties")
    func rejectsInvalidSwiftUsage() throws {
        let build = try buildExternalConsumer("InvalidModelProperty")
        #expect(build.status != 0)
        let errors = build.output.split(separator: "\n").filter { $0.contains(": error:") }
        for line in [22, 23, 24, 30] {
            #expect(errors.contains { $0.contains("InvalidModelProperty.swift:\(line):") },
                "Missing temporal handle rejection: \(errors.joined(separator: "\n"))")
        }
    }
}

func memberQuantifier(_ name: String, in module: String) throws -> (line: String, binder: String) {
    let line = try #require(module.split(separator: "\n").first { $0.hasPrefix("\(name) == ") })
    let quantifier = try #require(line.range(of: "\\A "))
    let scope = try #require(line[quantifier.upperBound...].range(of: " \\in members"))
    let binder = String(line[quantifier.upperBound..<scope.lowerBound])
    try #require(binder.range(of: "^[A-Za-z_][A-Za-z_0-9]*$", options: .regularExpression) != nil)
    return (String(line), binder)
}

func normalizedMemberDefinition(_ name: String, in module: String) throws -> String {
    let (line, binder) = try memberQuantifier(name, in: module)
    return line.replacingOccurrences(of: "\\b\(binder)\\b", with: "_process", options: .regularExpression)
}
