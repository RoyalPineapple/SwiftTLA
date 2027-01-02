import SwiftTLAGateCore
import SwiftTLAExport
@testable import UpstreamParity
import SwiftTLACompilerSupport
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import Testing
import Foundation
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
import SwiftTLAMacros

@Suite("TLA+ module bundles")
struct TLAModuleBundleTests {
  @Test("an external bundle requires a rooted dependency graph")
  func externalBundleRequiresRootedDependencies() {
    let root = TLAModuleFile(name: "Root", tla: "---- MODULE Root ----\n====\n")
    let imported = TLAModuleFile(name: "Imported", tla: "---- MODULE Imported ----\n====\n")
    let disconnected = TLAModuleBundle.external(root: root, imports: [imported])

    #expect(throws: TLAModuleBundleIntegrityError.unreachableModule(
      module: "Imported",
      root: "Root"
    )) {
      try disconnected.validateDeclaredClosure()
    }

    let connected = TLAModuleBundle.external(
      root: root,
      imports: [imported],
      dependencies: [.init(
        importingModule: "Root",
        importedModule: "Imported",
        structuralPath: ["Root", "Imported"]
      )]
    )
    #expect(throws: Never.self) {
      try connected.validateDeclaredClosure()
    }
  }

  @Test("a compiled bundle rejects an undeclared source file")
  func compiledBundleRejectsUndeclaredSource() throws {
    let compiled = try CheckedTurn(source: """
      @TLAModel struct Root {
        private(set) var count = 0
        @Action mutating func stay() {}
      }
      """, declaration: "Root").bundle
    let bundle = TLAModuleBundle(
      root: compiled.root,
      imports: compiled.imports + [
        TLAModuleFile(name: "Unexpected", tla: "---- MODULE Unexpected ----\n====\n")
      ],
      provenance: compiled.provenance
    )

    #expect(throws: TLAModuleBundleIntegrityError.undeclaredModule(
      module: "Unexpected",
      root: "Root"
    )) {
      try bundle.validateDeclaredClosure()
    }
  }

  @Test("a library may be checked but cannot be selected as a model")
  func libraryRootIsRefused() throws {
    let source = """
      @TLALibrary enum Folds {
        static func plus(_ x: Int, _ y: Int) -> Int { x + y }
      }
      """
    let input = Gate.check(source: source, file: "Folds.swift")
    try #require(input.diagnostics.isEmpty, "\(input.diagnostics)")
    #expect(input.models.isEmpty)
    #expect(throws: EvidenceFormatError.invalidField(record: "Folds", field: "expected one checked model")) {
      try CheckedGraphSpecification(result: input, declaration: "Folds")
    }
  }

  @Test("a root whose only behaviour is an assumption still exports")
  func assumptionRootExports() throws {
    let turn = try CheckedTurn(source: """
      @TLAModel struct AssumptionOnly { @Assumption var valid: Bool { 1 == 1 } }
      """, declaration: "AssumptionOnly")
    #expect(try turn.definition("valid") == "1 = 1")
    #expect(turn.bundle.tla.contains("\nASSUME valid\n"))
    #expect(!turn.bundle.tla.contains("\nNext =="))
  }

  @Test("a compiled bundle's identity covers its root module when it imports nothing")
  func identityCoversTheRoot() throws {
    func identity(_ claim: String) throws -> CompilationIdentity? {
      let result = Gate.check(source: "@TLAModel struct Root { @Assumption var valid: Bool { \(claim) } }", file: "Root.swift")
      try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
      let module = try #require(result.models.first).exported()
      let bundle = try module.comparisonBundle(checking: [], checkDeadlock: false, identity: CompilationIdentity(value: "native"))
      try #require(bundle.imports.isEmpty)
      guard case .compiled(let identity, _, _) = bundle.provenance else { return nil }
      return identity
    }
    let one = try #require(try identity("1 == 1"))
    #expect(one != CompilationIdentity(value: "native"))
    #expect(try identity("2 == 2") != one)
    #expect(try identity("1 == 1") == one)
  }
}
