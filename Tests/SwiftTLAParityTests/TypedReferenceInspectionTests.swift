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

  @Test
  func recognizesSingleActionInliningThroughComments() {
    let generated = module("""
      Step == x' = x
      Next == Step
      """)
    let translated = module("""
      (*
      Step == FALSE
      *)
      Next == x' = x
      """)

    #expect(GeneratedTLCOracle.translatorInlinesNext(action: "Step", generated: generated, translated: translated))
    #expect(!GeneratedTLCOracle.translatorInlinesNext(action: "Step", generated: generated, translated: generated))
  }

  @Test
  func rejectsCommentAndMultilineDisjunctionAsSingleActionReferences() {
    let commented = module("""
      Step == x' = x
      (*
      Next == Step
      *)
      Next == x' = x
      """)
    let disjunction = module(#"""
      Step == x' = x
      Other == x' = x + 1
      Next == Step
              \/ Other
      """#)
    let translated = module("Next == x' = x")

    #expect(!GeneratedTLCOracle.translatorInlinesNext(action: "Step", generated: commented, translated: translated))
    #expect(!GeneratedTLCOracle.translatorInlinesNext(action: "Step", generated: disjunction, translated: translated))
  }

  @Test
  func rejectsNormalizationWhenTranslatedActionIsLocal() {
    let declarations = "Step == x' = x\nNext == Step"
    let generated = module(declarations)
    let translated = module("LOCAL " + declarations)
    let unrelated = module("LOCAL Other == x' = x\nNext == x' = x")

    #expect(!GeneratedTLCOracle.translatorInlinesNext(action: "Step", generated: generated, translated: translated))
    #expect(GeneratedTLCOracle.translatorInlinesNext(action: "Step", generated: generated, translated: unrelated))
  }

  private func referenceConfiguration(_ declarations: String) throws -> TLCReferenceConfiguration {
    let input = try JSONSerialization.data(withJSONObject: [
      "declarations": declarations, "invariants": [], "properties": [], "postconditions": [], "checksDeadlock": false,
    ])
    return try JSONDecoder().decode(TLCReferenceConfiguration.self, from: input)
  }

  private func module(_ declarations: String) -> String {
    "---- MODULE InlineNext ----\nVARIABLE x\n\(declarations)\n====\n"
  }
}
