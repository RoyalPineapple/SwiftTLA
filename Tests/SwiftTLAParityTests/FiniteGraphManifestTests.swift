import PortTestScope
import Foundation
import Testing
import UpstreamParity

@Suite(PublishedPortsScope())
struct FiniteGraphManifestTests {
  @Test("every declared upstream case has a generated Swift validation path")
  func requiresNativeScenarioForEveryReferenceCase() throws {
    let manifest = try JSONDecoder().decode(FiniteGraphManifest.self,
      from: Data(contentsOf: projectURL("Verification/FiniteGraph/cases.json")))
    let nativeIDs = Set(try modelValidationScenarios().map(\.id)
      + assumptionValidationScenarios().map(\.id))
    let missing = Set(manifest.cases.map(\.id)).subtracting(nativeIDs)
    #expect(missing.isEmpty, "Missing native cases: \(missing.sorted())")
  }

  @Test("registered scenario IDs are unique and retain their authored bindings")
  func registeredScenarioIdentities() throws {
    let scenarios = try modelValidationScenarios()
    let ids = Set(scenarios.map(\.id))
    #expect(ids.count == scenarios.count)
    // Keep an independent registration list in the parity log for comparison with the shard runs.
    for (index, entry) in scenarios.enumerated() {
      print("Registered scenario \(index) \(entry.id)")
    }
    for (id, name) in [
      ("ewd840-0", "EWD840"),
      ("ewd840-ap", "APEWD840"),
      ("ewd840-json-0", "EWD840_json"),
      ("sync-termination-detection-ap", "APSyncTerminationDetection")
    ] {
      let individual = try modelValidationScenarios(caseID: id)
      #expect(individual.map(\.id) == [id])
      #expect(individual.first?.scenario.name == name)
      #expect(scenarios.first { $0.id == id }?.scenario.name == name)
    }
    let diagnostic = "diagnostic-nonempty-subset-selection-threemembers"
    #expect(try modelValidationScenarios(caseID: diagnostic).map(\.id) == [diagnostic])
    #expect(try modelValidationScenarios(caseID: "diagnostic-nonempty-subset-selection-unknown").isEmpty)
    for entry in try assumptionValidationScenarios() {
      #expect(try assumptionValidationScenarios(caseID: entry.id).map(\.id) == [entry.id])
      #expect(try modelValidationScenarios(caseID: entry.id).isEmpty)
    }
    #expect(ids.isDisjoint(with: ["ewd840-1", "ewd840-2", "sync-termination-detection-1"]))
    #expect(ids.isSuperset(of: [
      "diagnostic-nonempty-subset-selection-twomembers",
      "diagnostic-nonempty-subset-selection-threemembers"
    ]))
  }

  @Test("reference cases reject unknown comparison modes")
  func rejectsUnknownComparisonMode() throws {
    let source = try Data(contentsOf: projectURL("Verification/FiniteGraph/cases.json"))
    let text = String(decoding: source, as: UTF8.self)
      .replacingOccurrences(of: "\"decisive-counterexample\"", with: "\"partial-graph\"")
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(FiniteGraphManifest.self, from: Data(text.utf8))
    }
  }

  @Test("one native model can declare separate reference configurations")
  func acceptsMultipleConfigurations() throws {
    let manifest = try decodeCases(ids: ["hour-clock-default", "hour-clock-no-deadlock"])
    #expect(manifest.cases.map(\.id) == ["hour-clock-default", "hour-clock-no-deadlock"])
    #expect(manifest.cases.map(\.sourceModel.rawValue) == ["hour-clock", "hour-clock"])
    #expect(Set(manifest.cases.map(\.configuration)).count == 2)
  }

  @Test("reference cases reject unregistered and fixture-only models",
    arguments: ["not-registered", "counter", "selected-checks", "queens-four", "n-queens-four"])
  func rejectsNonUpstreamSourceModel(sourceModel: String) throws {
    var declaration = try caseDictionary(id: "hour-clock")
    declaration["sourceModel"] = sourceModel
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(FiniteGraphManifest.Case.self,
        from: JSONSerialization.data(withJSONObject: declaration))
    }
  }

  @Test("case identifiers remain unique across configurations")
  func rejectsDuplicateCaseIDs() {
    #expect(throws: EvidenceFormatError.duplicateID(kind: "finite graph case", id: "same")) {
      try decodeCases(ids: ["same", "same"])
    }
  }

  @Test("case identifiers cannot escape output directories or shadow the all selector",
    arguments: ["", "all", "../outside", "/tmp/outside", "a/b", ".", "..", "a\n", "é"])
  func rejectsInvalidCaseIDs(id: String) {
    #expect(throws: FiniteGraphCaseError.invalidIdentifier("case ID")) {
      try decodeCases(ids: [id])
    }
  }

  @Test("a missing case identity is not inferred from its source model")
  func requiresExplicitCaseID() {
    #expect(throws: DecodingError.self) {
      try decodeCases(ids: [nil])
    }
  }

  @Test("an assumption-only case requires an explicit expected verdict")
  func requiresAssumptionExpectation() throws {
    var declaration = try caseDictionary(id: "sums-even-0")
    declaration.removeValue(forKey: "assumptionExpectation")
    #expect(throws: EvidenceFormatError.invalidField(record: "sums-even-0", field: "assumption expectation")) {
      try JSONDecoder().decode(FiniteGraphManifest.Case.self,
        from: JSONSerialization.data(withJSONObject: declaration))
    }
  }

  @Test("assumption rendering rejects a scenario absent from its model")
  func rejectsUnknownAssumptionScenarioAtRender() throws {
    var declaration = try caseDictionary(id: "sums-even-0")
    declaration["scenario"] = "not-declared"
    let decoded = try JSONDecoder().decode(FiniteGraphManifest.Case.self,
      from: JSONSerialization.data(withJSONObject: declaration))
    #expect(throws: EvidenceFormatError.invalidField(record: "sums-even-0",
      field: "model-owned assumption scenario")) {
      try decoded.renderModel()
    }
  }

  private func caseDictionary(id: String) throws -> [String: Any] {
    let path = projectURL("Verification/FiniteGraph/cases.json")
    let source = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
    let cases = try #require(source["cases"] as? [[String: Any]])
    return try #require(cases.first { $0["id"] as? String == id })
  }

  private func decodeCases(ids: [String?]) throws -> FiniteGraphManifest {
    let original = try caseDictionary(id: "hour-clock")
    let variants = ids.enumerated().map { index, id in
      var variant = original
      variant["id"] = id
      variant["configuration"] = "hour-clock/variant-\(index).cfg"
      return variant
    }
    return try JSONDecoder().decode(FiniteGraphManifest.self,
      from: JSONSerialization.data(withJSONObject: ["schema": "FiniteGraphCases", "cases": variants]))
  }
}
