import PortTestScope
import Foundation
import SwiftTLA
import Testing
@testable import UpstreamParity

@Suite(PublishedPortsScope())
struct FiniteGraphCompilationTests {
  @Test("every declared finite graph case renders its generated model and preserves scenario selection")
  @MainActor
  func rendersRegisteredGeneratedModels() throws {
    let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
      from: Data(contentsOf: projectURL("Verification/FiniteGraph/cases.json")))
    var batch = CorpusRenderBatch()
    for declaration in manifest.cases {
      do {
        let rendered = try declaration.renderModel(in: &batch)
        try rendered.tlaBundle.validateDeclaredClosure()
        #expect(!rendered.tlaBundle.tla.isEmpty)
      } catch {
        Issue.record(error, "Rendering \(declaration.id)")
      }
    }
  }

  @Test("one compiled model preserves each scenario selection")
  func checksDistinctConfigurations() throws {
    var batch = CorpusRenderBatch()
    let scenarios = try ConfiguredCounter.scenarios()
    let first = try #require(scenarios.first)
    let second = try #require(scenarios.last)
    let initial = try batch.render(first)
    let other = try batch.render(second)
    #expect(initial.compiledValidation?.name == first.name)
    #expect(other.compiledValidation?.name == second.name)
    #expect(initial.tlaBundle.cfg != other.tlaBundle.cfg)
  }
}
