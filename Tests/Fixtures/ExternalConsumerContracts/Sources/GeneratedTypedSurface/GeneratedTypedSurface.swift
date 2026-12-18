import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct GeneratedTypedSurface: Sendable {
  public struct Packet: Hashable, Sendable {
    var count: Int
    var ready: Bool
    let labels: Set<Step>
    let text: String
  }

  public enum Step: String, CaseIterable {
    case advance
  }

  private(set) public var value = 0
  private(set) public var packet: Packet = Packet(count: 0, ready: false, labels: Set<Step>([Step.advance]), text: "e\u{301}")
  private(set) public var archive: Set<Packet> = Set<Packet>([
    Packet(count: 0, ready: false, labels: Set<Step>([Step.advance]), text: "e\u{301}"),
    Packet(count: 1, ready: false, labels: Set<Step>([Step.advance]), text: "e\u{301}")
  ])

  @Action("advance") mutating func advance() throws {
    try require(value < 1)
    value = packet.count + 1
    packet.count += 1
    packet.ready = true
    archive.insert(Packet(count: 1, ready: false, labels: Set<Step>([Step.advance]), text: "e\u{301}"))
  }

  @Invariant("ConsistentCount") var consistentCount: Bool { packet.count == value && archive.count == 2 }
}

private func requireSendable<Value: Sendable>(_: Value.Type) {}

requireSendable(GeneratedTypedSurface.self)
requireSendable(GeneratedTypedSurface.State.self)
requireSendable(GeneratedTypedSurface.Action.self)
requireSendable(GeneratedTypedSurface.Packet.self)

var machine = try GeneratedTypedSurface.Machine.makeMachine()
// An authored Swift String field is stored in precomposed form (_NativeString(sourceString:)),
// so the machine returns text that is equal to this decomposed source but not byte-identical.
let sourceText = "e\u{301}"
let requested = GeneratedTypedSurface.State(value: machine.state.value,
  packet: .init(count: machine.state.packet.count, ready: machine.state.packet.ready,
    labels: machine.state.packet.labels, text: "\(sourceText)"), archive: machine.state.archive)
guard try GeneratedTypedSurface.Machine.makeMachine(requested).snapshot == machine.snapshot else {
  throw FixtureError.invalidTransition
}
let action: GeneratedTypedSurface.Action = .advance
let transitionBefore = machine.state
try machine.send(action)

guard transitionBefore.value == 0,
      machine.state.value == 1,
      transitionBefore.packet.count == 0 && !transitionBefore.packet.ready,
      machine.state.packet.count == 1 && machine.state.packet.ready,
      transitionBefore.packet.labels == [.advance],
      machine.state.packet.labels == [.advance],
      transitionBefore.packet.text == sourceText,
      machine.state.packet.text == sourceText,
      transitionBefore.archive.map(\.count).sorted() == [0, 1],
      machine.state.archive.map(\.count).sorted() == [0, 1] else {
  throw FixtureError.invalidTransition
}

private enum FixtureError: Error {
  case invalidTransition
}

guard let packetToken = TLAStateProjection.Token(validating: "packet") else {
  throw FixtureError.invalidTransition
}
let projection = try machine.formalProjection(of: machine.snapshot)
guard let formalPacket = projection.value(for: packetToken),
      let projectedPacket = GeneratedTypedSurface.Packet(formalValue: formalPacket),
      projectedPacket == .init(count: 1, ready: true, labels: [.advance], text: sourceText) else {
  throw FixtureError.invalidTransition
}

@TLAModel
struct SparseDictionarySurface {
  typealias Slots = [Int: Int]
  typealias Flags = [Int: Bool]

  private(set) var values: Slots = [0: 7, 2: 9]
  private(set) var flags: Flags = [0: true, 2: false]
  private(set) var value: Int = anyOf(1...2)

  static var initial: State { .init(values: [0: 7, 2: 9], flags: [0: true, 2: false], value: 2) }

  @Action("update") mutating func update() { values[2] = value }
  @Action("copyFlag") mutating func copyFlag() { flags[2] = flags[0]! }
}

private func checkSparseDictionarySurface() throws {
  typealias Machine = SparseDictionarySurface.Machine
  let starts = try Machine.initialMachines()
  let initialFlags: SparseDictionarySurface.Flags = [0: true, 2: false]
  guard starts.count == 2, Set(starts.map(\.state.value)) == [1, 2],
        starts.allSatisfy({ $0.state.values == [0: 7, 2: 9] && $0.state.flags == initialFlags }) else {
    throw FixtureError.invalidTransition
  }

  var preferred = try Machine.makeMachine()
  var selected = try Machine.makeMachine(.init(values: [0: 7, 2: 9], flags: initialFlags, value: 1))
  guard preferred.state == SparseDictionarySurface.initial else {
    throw FixtureError.invalidTransition
  }
  do {
    _ = try Machine.makeMachine(.init(values: [0: 7, 2: 9], flags: initialFlags, value: 3))
    throw FixtureError.invalidTransition
  } catch GeneratedMachineError.invalidInitialState {
    // The requested value is outside the configured initial domain.
  }
  try preferred.send(.update)
  try selected.send(.update)
  let updated: SparseDictionarySurface.Slots = preferred.state.values
  guard updated == [0: 7, 2: 2], selected.state.values == [0: 7, 2: 1],
        updated[1] == nil, preferred.state.flags == initialFlags, selected.state.flags == initialFlags else {
    throw FixtureError.invalidTransition
  }

  try preferred.send(.copyFlag)
  let copied: SparseDictionarySurface.Flags = preferred.state.flags
  let projection = try preferred.formalProjection(of: preferred.snapshot)
  guard let flagsToken = TLAStateProjection.Token(validating: "flags"),
        copied == [0: true, 2: true], preferred.state.values == updated,
        projection.value(for: flagsToken) == copied.tlaValue else {
    throw FixtureError.invalidTransition
  }

  let current = try preferred.checkReport(properties: [], checkDeadlock: false, maximumStates: 16)
  let scenario = Machine.ValidationScenario.run("allDictionaryStarts", checking: [], deadlock: nil)
  let configured = try scenario.checkReport(maximumStates: 16)
  guard current.coverage.stopReason == .exhausted, configured.coverage.stopReason == .exhausted,
        current.context.startingSelection == .currentSnapshot, current.startingSnapshots == [preferred.snapshot],
        configured.context.startingSelection == .configuredCandidates,
        Set(configured.startingSnapshots) == Set(starts.map(\.snapshot)),
        !configured.startingSnapshots.contains(preferred.snapshot),
        try Machine.makeMachine().state == SparseDictionarySurface.initial else {
    throw FixtureError.invalidTransition
  }
}

try checkSparseDictionarySurface()
