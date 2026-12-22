@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import SwiftTLAGateCore
@testable import UpstreamParity

struct SymmetryDeclarationTests {
  @Test("Ordinary integers cannot be selected as TLC model values")
  func symmetryTLAOutput() throws {
    let source = """
      @TLAModel struct SymOut {
        private(set) var x: Int = #anyOf(1...3)
        @Invariant var positive: Bool { x >= 1 }
        @Symmetry var Symmx: Set<Int> { [1, 2, 3] }
      }
      """
    let result = Gate.check(source: source, file: "SymOut.swift")
    #expect(result.models.isEmpty)
    #expect(result.diagnostics.contains { $0.message.contains("sets of model values") })
    #expect(throws: EvidenceFormatError.self) {
      try CheckedGraphSpecification(result: result, declaration: "SymOut", symmetry: "SymmSymmx")
    }
    let valid = try CheckedGraphSpecification(source: """
      @TLAModel struct SymOut {
        enum Member: CaseIterable { case one, two, three }
        private(set) var x: Member = #anyOf(Member.allCases)
        @Symmetry var Symmx: Set<Member> { Set(Member.allCases) }
      }
      """, file: "SymOut.swift", declaration: "SymOut")
    #expect(valid.tlaBundle.tla.contains("Symmx == Permutations({one, two, three})"))
    #expect(!valid.tlaBundle.cfg.contains("SYMMETRY"))
    let selected = try valid.tlaBundle(symmetryReduction: .enabled(maximumPermutationCount: 6))
    #expect(selected.cfg.contains("SYMMETRY Symmx"))
  }

  @Test("Direct symmetry names and domains are validated during compilation")
  func invalidDirectSymmetryFailsCompilation() {
    let invalidName = symmetryOnly("InvalidSymmetryName", [SymmetrySet(variableName: "not-a-name", values: [.int(1)])])
    let emptyDomain = symmetryOnly("EmptySymmetryDomain", [SymmetrySet(variableName: "empty", values: [])])

    assertInvalidSymmetry(invalidName, path: "symmetrySets[0].name")
    assertInvalidSymmetry(emptyDomain, path: "symmetrySets[0].values")
  }

  @Test("Direct symmetry rendered names cannot collide with declarations")
  func directSymmetryRenderedNameCollisionFailsCompilation() {
    let collision = TLASpec(
      name: "SymmetryCollision", variables: [], actions: [], invariants: [],
      formalOperatorDefinitions: [FormalOperatorDefinition(name: "Symmowner", parameters: [], body: .value(.bool(true)))],
      symmetrySets: [SymmetrySet(variableName: "owner", values: [.int(1), .int(2)])]
    )

    assertInvalidSymmetry(collision, path: "symmetrySets[0].renderedName")
  }

  @Test("Direct symmetry domains must be disjoint")
  func overlappingDirectSymmetryFailsCompilation() {
    let overlap = symmetryOnly("OverlappingSymmetry", [
      SymmetrySet(variableName: "left", values: [.int(1), .int(2)]),
      SymmetrySet(variableName: "right", values: [.int(2), .int(3)])
    ])

    assertInvalidSymmetry(overlap, path: "symmetrySets[1].values")
  }

  @Test("Formal value ordering distinguishes same-sized composite values")
  func formalValueOrderingIsStructural() throws {
    let tupleOne = TLAValue.tuple([.int(1)])
    let tupleTwo = TLAValue.tuple([.int(2)])
    let setOne = TLAValue.set([.int(1)])
    let setTwo = TLAValue.set([.int(2)])
    let recordOne = TLAValue.record(["value": .int(1)])
    let recordTwo = TLAValue.record(["value": .int(2)])
    let functionOne = TLAValue.function([.int(0): .int(1)])
    let functionTwo = TLAValue.function([.int(0): .int(2)])

    #expect(Set([tupleTwo, tupleOne]).sorted() == [tupleOne, tupleTwo])
    #expect(Set([setTwo, setOne]).sorted() == [setOne, setTwo])
    #expect(Set([recordTwo, recordOne]).sorted() == [recordOne, recordTwo])
    #expect(Set([functionTwo, functionOne]).sorted() == [functionOne, functionTwo])

    let rendered = try CheckedGraphSpecification(source: """
      @TLAModel struct AtomicSymmetryCompositePayload {
        enum Member: CaseIterable { case b, a }
        private(set) var payload: [[Int]] = [[2], [1]]
        @Symmetry var Symmvalue: Set<Member> { Set(Member.allCases) }
      }
      """, file: "Composite.swift", declaration: "AtomicSymmetryCompositePayload").tlaBundle.tla
    #expect(rendered.contains("CONSTANTS a, b"))
    #expect(rendered.contains("Symmvalue == Permutations({b, a})"))
    #expect(rendered.contains("Init == payload = <<<<2>>, <<1>>>>"))
  }

  private func symmetryOnly(_ name: String, _ symmetrySets: [SymmetrySet]) -> TLASpec {
    TLASpec(name: name, variables: [], actions: [], invariants: [], symmetrySets: symmetrySets)
  }

  private func assertInvalidSymmetry(_ spec: TLASpec, path: String) {
    do {
      _ = try spec.compile()
      Issue.record("Expected direct symmetry compilation to fail")
    } catch let diagnostic as CompilationDiagnostic {
      #expect(diagnostic.code == .invalidSymmetryDeclaration)
      #expect(diagnostic.stage == .validation)
      #expect(diagnostic.path == path)
    } catch {
      Issue.record("Expected CompilationDiagnostic, got \(error)")
    }
  }
}
