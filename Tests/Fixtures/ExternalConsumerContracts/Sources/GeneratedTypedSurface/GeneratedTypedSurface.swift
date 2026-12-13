import SwiftTLA
import SwiftTLAMacros

@TLAModel
public enum GeneratedTypedSurface {
  public struct Packet: Hashable, Sendable, FormalCollectionElement {
    let count: Int
    let ready: Bool
    let labels: Set<Step>
    let text: String
  }

  public enum Step: String, CaseIterable, FormalCollectionElement {
    case advance
  }

  public struct State {
    public var value: Int
    public var packet: Packet
    public var archive: FormalSet<Packet>

    public static var initial: Self {
      .init(value: 0,
        packet: Packet(count: 0, ready: false, labels: Set<Step>([Step.advance]), text: "e\u{301}"),
        archive: FormalSet<Packet>([
          Packet(count: 0, ready: false, labels: Set<Step>([Step.advance]), text: "e\u{301}"),
          Packet(count: 1, ready: false, labels: Set<Step>([Step.advance]), text: "e\u{301}")]))
    }
  }

  public enum Action: String, CaseIterable, Sendable { case advance }

  public static var spec: TLASpec {
    #spec(State.self, actions: Action.self) { state in
      // An independent step: it writes two fields of `packet` in order, which a step of an
      // Algorithm (a PlusCal label) may not.
      Do(Action.advance, when: state.value < 1) {
        state.value.set(state.packet.count + 1)
        state.packet.count.set(state.packet.count + 1)
        state.packet.ready.set(true)
        state.archive.insert(Packet(count: 1, ready: false, labels: Set<Step>([Step.advance]), text: "e\u{301}"))
      }
      Invariant("ConsistentCount") { state.packet.count == state.value && state.archive.cardinality == 2 }
    }
  }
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
enum SparseDictionarySurface {
  typealias Slots = [Int: Int]
  typealias Flags = FormalDictionary<Int, Bool>

  struct State {
    var values: Slots
    var flags: Flags
    var value: Int

    static var initial: Self { .init(values: [0: 7, 2: 9], flags: [0: true, 2: false], value: 2) }
  }

  enum Action: String, CaseIterable, Sendable { case update, copyFlag }

  static var spec: TLASpec {
    #spec(State.self, actions: Action.self, initially: .init(value: 1...2)) { state in
      Do(Action.update) {
        Assign(state.values[2], to: state.value)
      }
      Do(Action.copyFlag) {
        Assign(state.flags[2], to: state.flags[0])
      }
    }
  }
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
  guard preferred.state == SparseDictionarySurface.State.initial else {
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
        try Machine.makeMachine().state == SparseDictionarySurface.State.initial else {
    throw FixtureError.invalidTransition
  }
}

try checkSparseDictionarySurface()
