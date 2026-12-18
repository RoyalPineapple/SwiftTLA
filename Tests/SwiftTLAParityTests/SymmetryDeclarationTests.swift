@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct SymmetryDeclarationTests {
  @Test("Ordinary integers cannot be selected as TLC model values")
  func symmetryTLAOutput() throws {
    let spec = TLASpec(
      name: "SymOut",
      variables: [NamedVar(
        name: "x", initialization: .memberOf(.setLiteral([.value(1), .value(2), .value(3)])),
        generatedSwiftType: "Int", origin: .source
      )],
      actions: [],
      invariants: [NamedStatePredicate(name: "TypeOK", body: .greaterOrEqual(.variable("x"), .value(1)))],
      symmetrySets: [SymmetrySet(variableName: "x", values: [.int(1), .int(2), .int(3)])]
    )
    let rendered = try spec.compile().productExport()
    let tla = rendered.tlaBundle.tla
    #expect(tla.contains("EXTENDS Integers, FiniteSets, Sequences, TLC"))
    #expect(tla.contains("Symmx == Permutations({1, 2, 3})"))
    #expect(tla.contains("Symmx"))
    #expect(!rendered.tlaBundle.cfg.contains("SYMMETRY"))
    #expect(throws: CompilationDiagnostic.self) {
      try rendered.tlaBundle(symmetryReduction: .enabled(maximumPermutationCount: 6))
    }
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

    let compilation = try TLASpec(
      name: "AtomicSymmetryCompositePayload",
      variables: [.init(name: "payload", initialization: .value(.tuple([tupleTwo, tupleOne])), origin: .compiler)],
      actions: [], invariants: [],
      symmetrySets: [.init(variableName: "value", values: [.int(2), .int(1)])]
    ).compile()
    let rendered = try compilation.productExport().tlaBundle.tla
    #expect(rendered.contains("Symmvalue == Permutations({1, 2})"))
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
