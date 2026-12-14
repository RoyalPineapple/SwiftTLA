import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("formal declaration ordering")
struct FormalDeclarationOrderingTests {
  @Test("dependencies must name a local declaration")
  func rejectsUnknownDependency() {
    let specification = TLASpec("UnknownDependency") {
      FormalDefinition("Refines", parameters: [], body: true, dependsOn: ["Missing"])
    }

    #expect(throws: CompilationDiagnostic.self) {
      try specification.compile()
    }
  }

  @Test("operator dependencies are declared before any definition that uses them")
  func declaresDependencyBeforeUse() throws {
    let specification = TLASpec("FormalDependency") {
      FormalDefinition("SafeAt", taking: Int.self) { _ in true }
      let safeAt: Expr<Bool> = FormalCall("SafeAt", 1)
      FormalDefinition(
        "TypeOK",
        parameters: [],
        body: safeAt,
        dependsOn: ["SafeAt"]
      )
      Invariant("Typed") { FormalCall(as: Bool.self, "TypeOK") }
    }

    // The export declares every definition in one RECURSIVE line first, so a definition may follow its use.
    let source = try specification.compile().productExport().tlaBundle.tla
    #expect(source.contains("\nRECURSIVE TypeOK, SafeAt(_)\nTypeOK == SafeAt(1)\nSafeAt(value0) == TRUE\n"))
  }

  @Test("declaration cycles fail before rendering")
  func rejectsCycle() {
    let specification = TLASpec("CyclicDependencies") {
      FormalDefinition("First", parameters: [], body: true, dependsOn: ["Second"])
      FormalDefinition("Second", parameters: [], body: true, dependsOn: ["First"])
    }

    #expect(throws: CompilationDiagnostic.self) {
      try specification.compile()
    }
  }
}
