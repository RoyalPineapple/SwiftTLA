import Foundation
import SwiftTLA
import SwiftTLACompiler
import SwiftTLAModelExpansion
import UpstreamParity

/// Compare a complete configured engine search and all its selected claims with pinned TLC.
@discardableResult
func compareEngineWithTLC<Scenario: ModelValidationScenario>(
    _ scenario: Scenario, declaration: String, id: String, maximumStates: Int = 100_000
) throws -> NativeValidationReport {
    let source = packageRoot().appendingPathComponent("Sources/EngineModels/\(declaration).swift")
    let rendered = try CompiledModel(contentsOf: source, declarationNamed: declaration, linked: engineLinkedDeclarations).render(validation: scenario)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    do {
        let (report, _) = try expectCompleteConfiguredTLCMatch(scenario: scenario, caseID: id, rendered: rendered,
            maximumStates: maximumStates, in: directory)
        try? FileManager.default.removeItem(at: directory)
        print("Semantic probe · \(id) · TLC=completed")
        return report
    } catch {
        print("Semantic probe · \(id) · failed evidence: \(directory.path)")
        throw error
    }
}
