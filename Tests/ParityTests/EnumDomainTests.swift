import Foundation
import SwiftTLAGateCore
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
@testable import UpstreamParity

struct EnumDomainTests {
  private func renderIntegerToggle(named name: String, withTypeInvariant: Bool = false) throws -> any GraphSpecification {
    let invariant = withTypeInvariant ? #"@TLAName("TypeOK") @Invariant var definedMode: Bool { mode == .idle || mode == .active }"# : ""
    return try CheckedGraphSpecification(source: """
      @TLAName("\(name)") @TLAModel
      struct IntegerToggle {
        enum Mode: Int, CaseIterable { case idle = 0, active = 1 }
        private(set) var mode: Mode = .idle

        @Action mutating func toggle() {
          mode = mode == .idle ? .active : .idle
        }
        \(invariant)
      }
      """, file: "IntegerToggle.swift", declaration: "IntegerToggle")
  }

  @Test("Int-backed enum TLA+ output uses raw values")
  func intEnumTLAOutput() throws {
    let tla = try renderIntegerToggle(named: "IntEnum").tlaBundle.tla
    #expect(tla.contains("mode = 0"))
    #expect(tla.contains("toggle =="))
  }

  @Test("String-backed enum defaults use canonical Swift strings in TLA+ output")
  func stringEnumTLAOutput() throws {
    let tla = try CheckedGraphSpecification(source: #"""
      @TLAModel
      struct StringEnum {
        enum Status: String, CaseIterable { case on = "e\u{301}", off }
        private(set) var state: Status = .on

        @Action mutating func toggle() {
          state = state == .on ? .off : .on
        }
      }
      """#, file: "StringEnum.swift", declaration: "StringEnum").tlaBundle.tla
    #expect(tla.contains("state = \(TLAValue.string("é").description)"))
    #expect(tla.contains("toggle =="))
  }

  @Test("Enum-backed spec produces valid TLA+ bundle")
  func enumBundle() throws {
    let bundle = try renderIntegerToggle(named: "IntEnumBundle", withTypeInvariant: true).tlaBundle
    #expect(bundle.tla.contains("MODULE"))
    #expect(bundle.tla.contains("\nVARIABLE mode\n"))
    #expect(bundle.cfg.contains("INVARIANT TypeOK"))
  }

  @Test("Enum vars work with stays expression")
  func enumStays() throws {
    let tla = try CheckedGraphSpecification(source: """
      @TLAModel
      struct EnumStays {
        enum Mode: Int, CaseIterable { case idle = 0, active = 1 }
        private(set) var phase: Mode = .idle

        @Action mutating func noop() throws { try #when(phase == .idle) }
      }
      """, file: "EnumStays.swift", declaration: "EnumStays").tlaBundle.tla
    #expect(tla.contains("UNCHANGED phase"))
  }

  @Test("integer-backed enum states retain typed toggles and raw TLA values")
  func checksIntegerEnumMachine() throws {
    let initialMachines = try IntEnumToggleModel.Machine.initialMachines()
    #expect(initialMachines.count == 1)
    let initial = try #require(initialMachines.first)
    #expect(IntEnumToggleModel.Mode.idle != .active)
    #expect(Set([IntEnumToggleModel.Mode.idle, .active]).count == 2)
    #expect(initial.state.mode.rawValue == 0)
    #expect(throws: GeneratedMachineError.invalidInitialState) {
      _ = try IntEnumToggleModel.Machine.makeMachine(.init(mode: .active))
    }
    let mode = try #require(TLAStateProjection.Token(validating: "mode"))
    #expect(try initial.formalProjection(of: initial.snapshot).value(for: mode) == .int(0))
    let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 2)
    #expect(graph.transitions.keys.map { $0.state.mode.rawValue }.sorted() == [0, 1])
    #expect(graph.transitions[initial.snapshot]?.first?.target.state.mode.rawValue == 1)
    let active = try #require(graph.transitions.keys.first { $0.state.mode.rawValue == 1 })
    #expect(active != initial.snapshot)
    #expect(try initial.formalProjection(of: active).value(for: mode) == .int(1))
    #expect(graph.transitions[active]?.first?.target.state.mode.rawValue == 0)
    #expect(graph.transitions.values.flatMap { $0 }.map(\.action) == [.toggle, .toggle])
    #expect(graph.safetyViolations.isEmpty)
    #expect(try checkedFixture(IntEnumToggleModel.Machine.self, in: "EnumDomainFixtures.swift").tlaBundle.tla.contains("mode = 0"))
  }

  @Test("authored identity overrides on enum state are rejected",
    arguments: ["static func == (lhs: Self, rhs: Self) -> Bool { true }",
                "func hash(into hasher: inout Hasher) { hasher.combine(0) }"])
  func rejectsCustomIntegerEnumIdentity(_ declaration: String) throws {
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("EnumDomainFixtures.swift")
    let source = try String(contentsOf: fixture, encoding: .utf8)
    let anchor = "case active = 1"
    try #require(source.components(separatedBy: anchor).count == 2)
    let changed = source.replacingOccurrences(of: anchor, with: "\(anchor)\n        \(declaration)")
    let result = Gate.check(source: changed, file: fixture.path)
    let name = declaration.contains("==") ? "==" : "hash"
    let rejection = try #require(result.diagnostics.first { $0.message.contains("`Mode` has a hand-written `\(name)") })
    #expect(String(decoding: Array(changed.utf8)[rejection.span.utf8], as: UTF8.self) == name)
    #expect(throws: EvidenceFormatError.self) {
      try CheckedGraphSpecification(result: result, declaration: "IntEnumToggleModel")
    }
    do {
      _ = try CompiledModel(source: changed, declarationNamed: "IntEnumToggleModel")
      Issue.record("Expected the authored identity override to be rejected")
    } catch let diagnostic as CompilationDiagnostic {
      #expect(diagnostic.code == .customEqualityInModelState)
      #expect(diagnostic.stage == .validation)
      #expect(diagnostic.path.hasSuffix(".Mode"))
    }
  }

  @Test("string-backed enum defaults retain typed toggles and canonical formal values")
  func checksStringEnumMachine() throws {
    let initial = try #require(StringEnumToggleModel.Machine.initialMachines().first)
    #expect(initial.state.status == .on)
    #expect(StringEnumToggleModel.Status.on.rawValue.utf8.elementsEqual("e\u{301}".utf8))
    #expect(StringEnumToggleModel.Status.on.tlaValue == .string("é"))
    #expect(StringEnumToggleModel.Status.alias.rawValue.utf8.elementsEqual("é".utf8))
    #expect(StringEnumToggleModel.Status.alias.tlaValue == .string("é"))
    let canonical = StringEnumToggleModel.State(status: .on)
    let equivalentAlias = StringEnumToggleModel.State(status: .alias)
    #expect(canonical.status != equivalentAlias.status)
    #expect(canonical == equivalentAlias)
    #expect(Set([canonical, equivalentAlias]).count == 1)
    let token = try #require(TLAStateProjection.Token(validating: "status"))
    let projection = try initial.formalProjection(of: initial.snapshot)
    let projected = try #require(projection.value(for: token))
    #expect(projected == .string("é"))
    #expect(StringEnumToggleModel.Status(formalValue: projected) == .on)
    var alias = try StringEnumToggleModel.Machine.makeMachine(equivalentAlias)
    #expect(alias.snapshot == initial.snapshot)
    #expect(Set([alias.snapshot, initial.snapshot]).count == 1)
    #expect(try alias.formalProjection(of: alias.snapshot).value(for: token) == projected)
    #expect(try alias.violatedInvariants(checking: [.TypeOK], atLevel: 1).isEmpty)
    try alias.step(.toggle)
    #expect(alias.state.status == .off)
    let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 2)
    #expect(Set(graph.transitions.keys.map(\.state.status)) == [.on, .off])
    #expect(graph.transitions[initial.snapshot]?.first?.target.state.status == .off)
    let off = try #require(graph.transitions.keys.first { $0.state.status == .off })
    #expect(graph.transitions[off]?.first?.target.state.status == .on)
    #expect(graph.transitions.values.flatMap { $0 }.map(\.action) == [.toggle, .toggle])
    #expect(graph.safetyViolations.isEmpty)
    let output = try checkedFixture(StringEnumToggleModel.Machine.self, in: "EnumDomainFixtures.swift")
    #expect(output.tlaBundle.tla.contains("status = \(TLAValue.string("é").description)"))
  }
}
