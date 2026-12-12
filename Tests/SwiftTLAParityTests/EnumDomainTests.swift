import Foundation
@testable import SwiftTLA
import SwiftTLANativeCompiler
import Testing

struct EnumDomainTests {
  @Test("Int-backed enum TLA+ output uses raw values")
  func intEnumTLAOutput() throws {
    let mode = Var<IntEnumToggleModel.Mode>("mode")
    let spec = TLASpec("IntEnum") {
      Variable(mode, IntEnumToggleModel.Mode.idle)
      Action("toggle") {
        (mode == IntEnumToggleModel.Mode.idle) && mode.becomes(IntEnumToggleModel.Mode.active)
          || (mode == IntEnumToggleModel.Mode.active) && mode.becomes(IntEnumToggleModel.Mode.idle)
      }
    }
    let tla = try spec.compile().productExport(registering: [IntEnumToggleModel.Mode.self]).tlaBundle.tla
    #expect(tla.contains("mode = 0"))
    #expect(tla.contains("toggle =="))
  }

  @Test("String-backed enum defaults use canonical Swift strings in TLA+ output")
  func stringEnumTLAOutput() throws {
    let state = Var<StringEnumToggleModel.Status>("state")
    let spec = TLASpec("StringEnum") {
      Variable(state, StringEnumToggleModel.Status.on)
      Action("toggle") {
        (state == StringEnumToggleModel.Status.on) && state.becomes(StringEnumToggleModel.Status.off)
          || (state == StringEnumToggleModel.Status.off) && state.becomes(StringEnumToggleModel.Status.on)
      }
    }
    let tla = try spec.compile().productExport(registering: [StringEnumToggleModel.Status.self]).tlaBundle.tla
    #expect(tla.contains("state = \(TLAValue.string("é").description)"))
    #expect(tla.contains("toggle =="))
  }

  @Test("Enum-backed spec produces valid TLA+ bundle")
  func enumBundle() throws {
    let mode = Var<IntEnumToggleModel.Mode>("mode")
    let spec = TLASpec("IntEnumBundle") {
      Variable(mode, IntEnumToggleModel.Mode.idle)
      Action("toggle") {
        (mode == IntEnumToggleModel.Mode.idle) && mode.becomes(IntEnumToggleModel.Mode.active)
          || (mode == IntEnumToggleModel.Mode.active) && mode.becomes(IntEnumToggleModel.Mode.idle)
      }
      Invariant("TypeOK") { (mode == IntEnumToggleModel.Mode.idle) || (mode == IntEnumToggleModel.Mode.active) }
    }
    let bundle = try spec.compile().productExport(registering: [IntEnumToggleModel.Mode.self]).tlaBundle
    #expect(bundle.tla.contains("MODULE"))
    #expect(bundle.tla.contains("VARIABLES mode"))
    #expect(bundle.cfg.contains("INVARIANT TypeOK"))
  }

  @Test("Enum vars work with stays expression")
  func enumStays() throws {
    let phase = Var<IntEnumToggleModel.Mode>("phase")
    let spec = TLASpec("EnumStays") {
      Variable(phase, IntEnumToggleModel.Mode.idle)
      Action("noop") {
        (phase == IntEnumToggleModel.Mode.idle) && phase.stays
      }
    }
    let tla = try spec.compile().productExport(registering: [IntEnumToggleModel.Mode.self]).tlaBundle.tla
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
    #expect(try compiledFixture(IntEnumToggleModel.self, in: "EnumDomainFixtures.swift").render().tlaBundle.tla.contains("mode = 0"))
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
    #expect(canonical == equivalentAlias)
    #expect(Set([canonical, equivalentAlias]).count == 1)
    let token = try #require(TLAStateProjection.Token(validating: "status"))
    let projection = try initial.formalProjection(of: initial.snapshot)
    let projected = try #require(projection.value(for: token))
    #expect(projected == .string("é"))
    #expect(StringEnumToggleModel.Status(formalValue: projected) == .on)
    var alias = try StringEnumToggleModel.Machine.makeMachine(.init(status: .alias))
    #expect(try alias.formalProjection(of: alias.snapshot).value(for: token) == projected)
    #expect(try alias.violatedInvariants(checking: [.TypeOK], atLevel: 1).isEmpty)
    try alias.send(.toggle)
    #expect(alias.state.status == .off)
    let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 2)
    #expect(Set(graph.transitions.keys.map(\.state.status)) == [.on, .off])
    #expect(graph.transitions[initial.snapshot]?.first?.target.state.status == .off)
    let off = try #require(graph.transitions.keys.first { $0.state.status == .off })
    #expect(graph.transitions[off]?.first?.target.state.status == .on)
    #expect(graph.transitions.values.flatMap { $0 }.map(\.action) == [.toggle, .toggle])
    #expect(graph.safetyViolations.isEmpty)
    #expect(try compiledFixture(StringEnumToggleModel.self, in: "EnumDomainFixtures.swift").render().tlaBundle.tla.contains("status = \(TLAValue.string("é").description)"))
  }
}
