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

  @Test("a batch preserves each scenario selection and rejects changed authored input")
  func checksSourceBetweenConfigurations() throws {
    let relative = "Sources/UpstreamParity/ValidationModels/ConfiguredCounter.swift"
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = root.appendingPathComponent(relative)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.copyItem(at: projectURL(relative), to: file)
    var batch = CorpusRenderBatch(root: root)
    let scenarios = try ConfiguredCounter.Machine.validationScenarios()
    let first = try #require(scenarios.first)
    let second = try #require(scenarios.last)
    let initial = try batch.render(first)
    let other = try batch.render(second)
    #expect(initial.compiledValidation?.name == first.name)
    #expect(other.compiledValidation?.name == second.name)
    #expect(initial.tlaBundle.cfg != other.tlaBundle.cfg)
    try Data("struct Unrelated {}".utf8).write(to: file)
    do {
      _ = try batch.render(first)
      Issue.record("A prior compilation survived replacement of its authored input")
    } catch let error as CompilationDiagnostic {
      #expect(error.code == .unknownReference)
    }
  }
}
