import Foundation
import Testing
@testable import UpstreamParity

struct ReferenceConfigurationDecodingTests {
  @Test("reference configuration decoding preserves every declared check")
  func preservesCheckDeclarations() throws {
    let input = Data(#"{"declarations":"SPECIFICATION Spec\n","invariants":["Safe"],"properties":["Live"],"postconditions":["TraceAccepted"],"checksDeadlock":true}"#.utf8)
    let configuration = try JSONDecoder().decode(TLCReferenceConfiguration.self, from: input)
    #expect(configuration.declarations == "SPECIFICATION Spec\n")
    #expect(configuration.invariants == ["Safe"])
    #expect(configuration.properties == ["Live"])
    #expect(configuration.postconditions == ["TraceAccepted"])
    #expect(configuration.checksDeadlock)
  }

  @Test("reference configuration decoding rejects fields it cannot preserve")
  func rejectsUnknownFields() {
    let input = Data(#"{"declarations":"SPECIFICATION Spec\n","invariants":[],"properties":[],"postconditions":[],"checksDeadlock":false,"extraChecks":["MustHold"]}"#.utf8)
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(TLCReferenceConfiguration.self, from: input)
    }
  }

  @Test("reference configuration decoding requires typed check selection", arguments: [
    #"{"declarations":"SPECIFICATION Spec\n","invariants":[],"properties":[],"postconditions":[]}"#,
    #"{"declarations":"SPECIFICATION Spec\n","invariants":[],"properties":[],"postconditions":[],"checksDeadlock":"false"}"#,
    #"{"declarations":"SPECIFICATION Spec\n","invariants":[1],"properties":[],"postconditions":[],"checksDeadlock":false}"#,
  ])
  func rejectsMalformedCheckSelection(input: String) {
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(TLCReferenceConfiguration.self, from: Data(input.utf8))
    }
  }

  @Test("a not-covered check leaves the comparison and must be one the reference declares")
  func notCoveredChecksLeaveTheComparison() throws {
    let input = Data(#"{"declarations":"SPECIFICATION FairSpec\n","invariants":["TypeOK","Safety"],"properties":["Convergence"],"postconditions":[],"checksDeadlock":false}"#.utf8)
    let configuration = try JSONDecoder().decode(TLCReferenceConfiguration.self, from: input)
    let compared = try configuration.excluding(["Convergence"])
    #expect(compared.invariants == ["TypeOK", "Safety"])
    #expect(compared.properties.isEmpty)
    #expect(compared.declarations == configuration.declarations)
    #expect(throws: TLCPropertyCheckError.self) { try configuration.excluding(["Liveness"]) }
  }
}
