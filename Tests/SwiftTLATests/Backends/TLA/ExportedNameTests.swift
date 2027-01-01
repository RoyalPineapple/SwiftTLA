import SwiftTLACompilerSupport
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
import TLAPlusParser
import TLAPlusSyntax
import UpstreamParity

/// Names that reach TLA+ from a library: the module a library comes from and the
/// namespace its functions are exported under. Each model goes through `@TLAModel`
/// and the gate, and every emitted module must parse as TLA+.
@Suite("Exported library names")
struct ExportedNameTests {
  @Test("an imported library keeps its source name and closes into a legal root module", arguments: [
    ("FormalArithmetic", "FormalArithmetic"), ("WF_Arithmetic", "_WF_Arithmetic"),
    ("SF_Arithmetic", "_SF_Arithmetic"), ("_1", "v_1"), ("Sequences", "Sequences_1")
  ])
  func importedLibraryModuleName(name: String, module: String) throws {
    let consumer = [("UsesFormalArithmetic.swift", """
      import \(module)
      @TLAModel struct UsesFormalArithmetic {
        private(set) var value = 1
        @Invariant var TwiceIsTwo: Bool { \(name).Twice(value) == 2 }
      }
      """)]
    let library = [("Arithmetic.swift", """
      @TLALibrary enum \(name) {
        static func Twice(_ value: Int) -> Int { value * 2 }
      }
      """)]
    let input = Gate.check(sources: consumer, libraries: [module: library])
    try #require(input.diagnostics.isEmpty, "\(input.diagnostics)")
    let bundle = try #require(input.models.first).exported().comparisonBundle(checking: [], checkDeadlock: false)

    // The library closes into the consumer's own module: one file, whose name, header and
    // configuration all agree, and no reference to a module that is not in the bundle.
    #expect(bundle.imports.isEmpty)
    #expect(bundle.root.name == "UsesFormalArithmetic")
    #expect(bundle.tla.contains(" MODULE UsesFormalArithmetic "))
    #expect(!bundle.tla.contains("EXTENDS \(name)") && !bundle.tla.contains("EXTENDS \(module)"))
    #expect(!bundle.tla.contains("INSTANCE \(name)") && !bundle.tla.contains("INSTANCE \(module)"))
    try bundle.validateDeclaredClosure()

    let helper = Self.helper(name)
    let module = try Self.parse(bundle.tla)
    #expect(try Self.definition(helper, in: module) == "value2 * 2")
    #expect(try Self.definition("TwiceIsTwo", in: module) == "\(helper)(value) = 2")

    // Without the library the import has nothing to resolve.
    #expect(!Gate.check(sources: consumer).diagnostics.isEmpty)
  }

  @Test("a library namespace keeps its source name and gets a legal emitted name", arguments: [
    "Math", "Init", "Next", "Spec", "vars", "Len", "TRUE", "FALSE", "BOOLEAN", "STRING", "WF_Math", "SF_Math", "_1"
  ])
  func libraryNamespace(name: String) throws {
    let bundle = try Self.bundle("""
      @TLALibrary enum \(name) {
        static func Twice(_ value: Int) -> Int { value * 2 }
      }
      @TLAModel struct UsesInstanceArithmetic {
        private(set) var value = 1
        @Action mutating func Stay() { #when(value == 1) }
        @Invariant var ValueIsTwoTimesOne: Bool { \(name).Twice(value) == 2 }
      }
      """, declaration: "UsesInstanceArithmetic")
    let helper = Self.helper(name)
    let module = try Self.parse(bundle.tla)
    #expect(try Self.definition(helper, in: module) == "value2 * 2")
    #expect(try Self.definition("ValueIsTwoTimesOne", in: module) == "\(helper)(value) = 2")
    // The namespace never leaks out as a definition of its own: `Init`, `Next`, `Spec`
    // and `vars` stay the module's own, defined once each.
    for reserved in ["Init", "Next", "Spec", "vars"] where bundle.tla.contains("\n\(reserved) ==") {
      #expect(try Self.definitions(reserved, in: module) == 1)
    }
    #expect(bundle.imports.isEmpty)
  }

  @Test("a library function and a model declaration that would share an emitted name stay apart",
        arguments: ["Math_Twice", "Math_Twice_defined"])
  func libraryNamespaceAvoidsTheModelsNames(claim: String) throws {
    let bundle = try Self.bundle("""
      @TLALibrary enum Math {
        static func Twice(_ value: Int) -> Int { value * 2 }
      }
      @TLAModel struct CrowdedNamespace {
        private(set) var value = 1
        @Action mutating func Stay() { #when(value == 1) }
        @Invariant var \(claim): Bool { Math.Twice(value) == 2 }
      }
      """, declaration: "CrowdedNamespace")
    let module = try Self.parse(bundle.tla)
    let names = module.module.units.compactMap { $0.as(OperatorDeclSyntax.self)?.definedName }
    #expect(Set(names).count == names.count, "\(names)")
    // The claim keeps the author's name; the library function moves aside.
    let invariant = try Self.definition(claim, in: module)
    let call = try #require(invariant.split(separator: "(").first.map(String.init))
    #expect(call != claim && call.hasPrefix("Math_Twice"))
    #expect(try Self.definition(call, in: module) == "value2 * 2")
    #expect(invariant == "\(call)(value) = 2")
  }

  // MARK: - Helpers

  private static func helper(_ name: String) -> String {
    name.hasPrefix("WF_") || name.hasPrefix("SF_") ? "_\(name)_Twice" : "\(name)_Twice"
  }

  private static func bundle(_ source: String, declaration: String) throws -> TLAModuleBundle {
    let result = Gate.check(source: source, file: "Model.swift")
    try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
    let matches = result.declarations.filter { $0.record.name == declaration }
    try #require(matches.count == 1)
    return try #require(matches.first).model.exported().comparisonBundle(checking: [], checkDeadlock: false)
  }

  private static func parse(_ tla: String) throws -> TLAPlusSyntax.SourceFileSyntax {
    let parsed = try AuthoredSwiftSource.withCompilerStack {
      var parser = TLAPlusParser.Parser(tla, maximumNestingLevel: AuthoredSwiftSource.maximumNestingLevel)
      return TLAPlusSyntax.SourceFileSyntax.parse(from: &parser)
    }
    try #require(!parsed.hasError, "\(tla)")
    return parsed
  }

  private static func definitions(_ name: String, in module: TLAPlusSyntax.SourceFileSyntax) throws -> Int {
    module.module.units.compactMap { $0.as(OperatorDeclSyntax.self) }.filter { $0.definedName == name }.count
  }

  private static func definition(_ name: String, in module: TLAPlusSyntax.SourceFileSyntax) throws -> String {
    let matches = module.module.units.compactMap { $0.as(OperatorDeclSyntax.self) }.filter { $0.definedName == name }
    try #require(matches.count == 1, "Expected one definition of \(name)")
    return try #require(matches.first).body.trimmedDescription
  }
}
