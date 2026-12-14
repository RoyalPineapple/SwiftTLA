import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct EnumDomainTests {
  private func renderIntegerToggle(named name: String, withTypeInvariant: Bool = false) throws -> RenderedSpecification {
    let invariant = withTypeInvariant ? #"Invariant("TypeOK") { state.mode == Mode.idle || state.mode == Mode.active }"# : ""
    return try CompiledModel(source: """
      @TLAModel
      enum IntegerToggle {
        enum Mode: Int, CaseIterable { case idle = 0, active = 1 }
        struct State { var mode: Mode = Mode.idle }
        enum Action: String, CaseIterable, Sendable { case toggle }

        static var spec: TLASpec {
          #spec(State.self, actions: Action.self, named: "\(name)") { state in
            SwiftTLA.Action("toggle") {
              (state.mode == Mode.idle) && state.mode.becomes(Mode.active)
                || (state.mode == Mode.active) && state.mode.becomes(Mode.idle)
            }
            \(invariant)
          }
        }
      }
      """, declarationNamed: "IntegerToggle").render()
  }

  @Test("Int-backed enum TLA+ output uses raw values")
  func intEnumTLAOutput() throws {
    let tla = try renderIntegerToggle(named: "IntEnum").tlaBundle.tla
    #expect(tla.contains("mode = 0"))
    #expect(tla.contains("toggle =="))
  }

  @Test("String-backed enum defaults use canonical Swift strings in TLA+ output")
  func stringEnumTLAOutput() throws {
    let tla = try CompiledModel(source: #"""
      @TLAModel
      enum StringEnum {
        enum Status: String, CaseIterable { case on = "e\u{301}", off }
        struct State { var state: Status = Status.on }
        enum Action: String, CaseIterable, Sendable { case toggle }

        static var spec: TLASpec {
          #spec(State.self, actions: Action.self) { fields in
            SwiftTLA.Action("toggle") {
              (fields.state == Status.on) && fields.state.becomes(Status.off)
                || (fields.state == Status.off) && fields.state.becomes(Status.on)
            }
          }
        }
      }
      """#, declarationNamed: "StringEnum").render().tlaBundle.tla
    #expect(tla.contains("state = \(TLAValue.string("é").description)"))
    #expect(tla.contains("toggle =="))
  }

  @Test("Enum-backed spec produces valid TLA+ bundle")
  func enumBundle() throws {
    let bundle = try renderIntegerToggle(named: "IntEnumBundle", withTypeInvariant: true).tlaBundle
    #expect(bundle.tla.contains("MODULE"))
    #expect(bundle.tla.contains("VARIABLES mode"))
    #expect(bundle.cfg.contains("INVARIANT TypeOK"))
  }

  @Test("Enum vars work with stays expression")
  func enumStays() throws {
    let tla = try CompiledModel(source: """
      @TLAModel
      enum EnumStays {
        enum Mode: Int, CaseIterable { case idle = 0, active = 1 }
        struct State { var phase: Mode = Mode.idle }
        enum Action: String, CaseIterable, Sendable { case noop }

        static var spec: TLASpec {
          #spec(State.self, actions: Action.self) { state in
            SwiftTLA.Action("noop") { (state.phase == Mode.idle) && state.phase.stays }
          }
        }
      }
      """, declarationNamed: "EnumStays").render().tlaBundle.tla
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
