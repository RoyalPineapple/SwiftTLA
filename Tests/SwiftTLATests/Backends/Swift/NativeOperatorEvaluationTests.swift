import Testing
@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLACompiler

/// `read` looks up a key the table does not hold.
@TLAModel
struct MissingFunctionKey {
    private(set) var table: [Int: Int] = [0: 42]
    private(set) var key: Int = 1
    private(set) var result: Int = 0

    @Action mutating func read() {
        result = table[key]!
    }
}

@Suite struct NativeOperatorEvaluationTests {
    @Test("a function read outside its domain has a matching failure rule in the TLA export")
    func missingFunctionKeyFails() throws {
        let rendered = try compiledFixture(MissingFunctionKey.self, in: "NativeOperatorEvaluationTests.swift").render()
        #expect(rendered.intrinsicInvariantNames.contains("__SwiftTLAEvaluationOK"))
        let declarations = rendered.tlaBundle.root.tla.split(separator: "\n")
        let failure = try #require(declarations.first {
            $0.hasPrefix("__SwiftTLAFunctionArgumentOutsideDomainFailure0 ==")
        })
        #expect(failure.contains("key \\in DOMAIN (table)"))
    }

    #if os(macOS) || os(Linux)
    @Test("a function read outside its domain stops the process when the machine takes the step")
    func missingFunctionKeyStops() async {
        await #expect(processExitsWith: .failure) {
            // A thrown error returns normally, so only a stop of the process fails the child.
            var machine = try? MissingFunctionKey.Machine.makeMachine()
            _ = try? machine?.send(.read)
        }
    }
    #endif
}
