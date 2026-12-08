import Foundation
@testable import SwiftTLA
import SwiftTLACompilerSupport
import Testing
import UpstreamPorts

struct GlowingProductCorpusFailureTests {
    @Test("The TLA output checker rejects a different choice guard or a different candidate")
    func rejectChangedCandidateGuard() throws {
        let compilation = try syntaxSpecification(GlowingProductModel.self, in: "../../Ports/Sources/UpstreamPorts/glowingRaccoon/GlowingProduct.swift")
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let output = try program.renderModule()
        let renderer = CompiledTLARenderer(moduleName: program.moduleName, reservedNames: [],
            layout: program.layout, bindings: .init(binders: program.binderNames),
            operators: compilation.semantics.operators, actions: program.behavior.actions,
            functions: program.functions, enums: program.enums, parameterDomains: program.behavior.parameterDomains)
        let invariant = try #require(output.configuration.intrinsicInvariants.first { $0.hasPrefix("__SwiftTLAEvaluationOK") })
        func verify(_ module: String, _ declarations: [String]) throws {
            try StraightLineRenderedActionCheck.verifyEvaluationSelection(program.behavior,
                module: module, failureDeclarations: declarations, evaluationInvariant: invariant,
                configuration: output.configuration, renderer: renderer)
        }
        let declarations = output.evaluationFailureDeclarations
        try verify(output.renderedModuleSource, declarations)
        let definition = try #require(declarations.first { $0.hasPrefix("LOCAL __SwiftTLACandidateFails") })
        let header = try #require(definition.components(separatedBy: " == ").first)
        let calls = declarations.filter { $0.hasPrefix("LOCAL __SwiftTLACandidateFails") }.compactMap {
            $0.components(separatedBy: " == ").first.map { String($0.dropFirst("LOCAL ".count)) }
        }
        let body = String(definition.dropFirst((header + " == ").count))
        #expect(output.renderedModuleSource.components(separatedBy: body).count == 2)
        var mutations = [(definition, header + " == FALSE")]
        for prefix in ["__SwiftTLAOverflowFailure", "__SwiftTLAOverflowOperands", "__SwiftTLAAnyEvaluationFailure"] {
            let original = try #require(declarations.first { row in
                row.hasPrefix(prefix) && calls.contains(where: row.contains)
            })
            let call = try #require(calls.first(where: original.contains))
            let lastArgument = try #require(call.lastIndex(where: { $0 == "(" || $0 == " " }))
            let wrongCall = String(call[...lastArgument]) + "0)"
            mutations.append((original, original.replacingOccurrences(of: call, with: wrongCall)))
        }
        for (original, changed) in mutations {
            try #require(original != changed)
            let module = output.renderedModuleSource.replacingOccurrences(of: original, with: changed)
            try #require(module != output.renderedModuleSource)
            #expect(throws: CompilationDiagnostic.self) {
                try verify(module, declarations.map { $0 == original ? changed : $0 })
            }
        }
    }

    @Test("Annealing reports the first failing choice and commits none of its preceding writes")
    func orderedAnnealingFailure() throws {
        let state = GlowingProductModel.Machine.State(tee: "Hot", primer: 2, longTemplate: 1,
            shortTemplate: 2, tinyTemplate: 0, longHybrid: Int.max, shortHybrid: Int.max - 1,
            tinyHybrid: 0, longLongDouble: 0, shortLongDouble: 0, tinyShortDouble: 0,
            product: 0, stage: "ready", cycle: 0)
        var machine = GlowingProductModel.Machine._machineForRefinement(state,
            configuration: .init(initialDNA: 5, initialPrimer: 5))
        // (0, 2, 0) fails before (1, 0, 0), whose addition has different operands.
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max - 1, 2])) {
            try machine.send(.anneal)
        }
        #expect(machine.state == state)
    }
}
