import Foundation
import Testing
@testable import UpstreamParity

struct TypedReferenceInspectionTests {
  @Test(arguments: ["INIT Init\nNEXT Step\n", "SPECIFICATION Spec\n"])
  func distinguishesModelValueFromBehaviorDirective(behavior: String) throws {
    let constants = #"""
      \* SPECIFICATION Comment
      CONSTANT BOOLEAN = NEXT
      CONSTANT Nat <- [NEXT]INVARIANT
      CONSTANT Keys = {{NEXT, k1}, {VIEW}}

      """#
    let withoutBehavior = try referenceConfiguration(constants)
    let withBehavior = try referenceConfiguration(constants + behavior)

    #expect(try !withoutBehavior.selectsBehavior())
    #expect(try withBehavior.selectsBehavior())
    #expect(withBehavior.declarations == constants + behavior)
  }

  @Test(arguments: ["CONSTANT Alias = {NEXT\n", "orphan\nSPECIFICATION Spec\n"])
  func rejectsRecoveredConfiguration(_ declarations: String) throws {
    let configuration = try referenceConfiguration(declarations)

    #expect(throws: EvidenceFormatError.invalidField(record: "TLC reference configuration", field: "declarations")) {
      try configuration.selectsBehavior()
    }
  }

  private func referenceConfiguration(_ declarations: String) throws -> TLCReferenceConfiguration {
    let input = try JSONSerialization.data(withJSONObject: [
      "declarations": declarations, "invariants": [], "properties": [], "postconditions": [], "checksDeadlock": false,
    ])
    return try JSONDecoder().decode(TLCReferenceConfiguration.self, from: input)
  }
}
