import Testing
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Typed sequence mapping")
struct SequenceMappingTests {
    @Test("one-based mapping preserves order in compiled, generated, and rendered semantics")
    func oneBasedMapping() throws {
        let values: Expr<[Int]> = SequenceMapping(length: 3) { index in index.expr * 2 }
        #expect(try evaluateClosed(values.stateExpr) == .tuple([.int(2), .int(4), .int(6)]))

        let scenario = SequenceMappingFixture.ValidationScenario(name: "mapped")
        #expect(try scenario.evaluateAssumptions().satisfied)
        let rendered = try compiledFixture(SequenceMappingFixture.self, in: "SequenceMappingFixtures.swift")
            .render(validation: scenario).tlaBundle.tla
        // Swift's `(1...3).map` exports as a function over `1..n`, where n is the range's count computed from its bounds.
        #expect(rendered.contains("1.."))
        #expect(rendered.contains("|->"))
    }

    @Test("an initial mapping over a configured length equals plain Swift's map over one through the length",
          arguments: [-3, 0, 1, 2, 7])
    func configuredInitialArrays(length: Int) throws {
        let machine = try ConfiguredSequenceMapping.Machine.makeMachine(configuration: .init(length: length, scale: 3))
        let indices: [Int] = length < 1 ? [] : Array(1...length)
        #expect(machine.state.scaled == indices.map { $0 * 3 })
        #expect(machine.state.even == indices.map { $0 % 2 == 0 })
    }

    @Test("an initial mapping over one through a length builds its array directly, without a set, a sort or a dictionary")
    func directInitialArray() throws {
        let program = try compiledFixture(ConfiguredSequenceMapping.self, in: "SequenceMappingFixtures.swift").program
        var emitter = SwiftEmitter(model: try MacroCompilation(program: program,
            surface: GeneratedSurface(typeName: "ConfiguredSequenceMapping")))
        let machine = try emitter.machineMembers().map(\.description).joined(separator: "\n")
        #expect(machine.contains("SwiftTLA._nativeSequenceOffsets(length:"))
        for helper in ["sequenceElements(", "integerRange(", "_nativeSequenceElements(", "_nativeIntegerRange("] {
            #expect(!machine.contains(helper), "\(helper)")
        }
    }
}
