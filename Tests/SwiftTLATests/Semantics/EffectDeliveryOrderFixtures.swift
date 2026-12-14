import Foundation
import SwiftTLA
import SwiftTLAMacros

@MainActor
@TLAEffects
protocol DeliveryEffects: Sendable {
    func open(channel: Int)
    func label(name: String, urgent: Bool)
    func close()
}

@TLAEffects
enum DeliveryCommand: Hashable, Sendable {
    case open(channel: Int)
    case label(name: String, urgent: Bool)
    case close
}

/// `begin` issues three requests around its assignment. `reply` is the response a receiver sends back.
/// `split` has two successors. `overflow` fails in evaluation after it issued a request.
@TLAModel
enum ProtocolEffectDelivery {
    struct State {
        var stage: Int = 0
        var load: Int = 9_223_372_036_854_775_807
    }

    enum Action: String, CaseIterable, Sendable { case begin, reply, split, overflow }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, effects: DeliveryEffects.self) { state, effects in
            Do(Action.begin, when: state.stage == 0) {
                effects.open(channel: state.stage)
                state.stage.set(1)
                effects.label(name: "ready", urgent: true)
                effects.close()
            }
            Do(Action.reply, when: state.stage == 1) {
                state.stage.set(2)
                effects.close()
            }
            Do(Action.split) {
                Either {
                    effects.close()
                } or: {
                    effects.open(channel: state.stage)
                }
            }
            Do(Action.overflow) {
                effects.close()
                state.load.set(state.load + 1)
            }
        }
    }
}

/// The same steps as `ProtocolEffectDelivery`, delivered to an enum receiver.
@TLAModel
enum EnumEffectDelivery {
    struct State {
        var stage: Int = 0
        var load: Int = 9_223_372_036_854_775_807
    }

    enum Action: String, CaseIterable, Sendable { case begin, reply, split, overflow }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, effects: DeliveryCommand.self) { state, effects in
            Do(Action.begin, when: state.stage == 0) {
                effects.open(channel: state.stage)
                state.stage.set(1)
                effects.label(name: "ready", urgent: true)
                effects.close()
            }
            Do(Action.reply, when: state.stage == 1) {
                state.stage.set(2)
                effects.close()
            }
            Do(Action.split) {
                Either {
                    effects.close()
                } or: {
                    effects.open(channel: state.stage)
                }
            }
            Do(Action.overflow) {
                effects.close()
                state.load.set(state.load + 1)
            }
        }
    }
}

@TLAModel
enum AlternativeEffectCommit {
    struct State {
        var count: Int = 0
        var limit: Int = 9_223_372_036_854_775_807
    }

    enum Action: String, CaseIterable, Sendable { case duplicate, overflowFirst, overflowLast }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, effects: DeliveryCommand.self) { state, effects in
            Do(Action.duplicate) {
                Either {
                    When(state.count == 0) {
                        state.count.set(7)
                        effects.open(channel: state.count)
                    }
                    When(state.count == 0) {
                        state.count.set(7)
                        effects.open(channel: state.count)
                    }
                }
            }
            Do(Action.overflowFirst) {
                Either {
                    When(state.count == 0) {
                        state.count.set(3)
                        effects.open(channel: state.count)
                        state.count.set(state.limit + 1)
                    }
                    When(state.count == 0) {
                        state.count.set(7)
                        effects.open(channel: state.count)
                    }
                }
            }
            Do(Action.overflowLast) {
                Either {
                    When(state.count == 0) {
                        state.count.set(7)
                        effects.open(channel: state.count)
                    }
                    When(state.count == 0) {
                        state.count.set(3)
                        effects.open(channel: state.count)
                        state.count.set(state.limit + 1)
                    }
                }
            }
        }
    }
}

/// One request as the receiver saw it arrive.
struct DeliveryRecord: Equatable, Sendable {
    var command: DeliveryCommand
    /// The session's committed `stage` when the request arrived.
    var stage: Int
    var onMainThread: Bool
}

struct DeliveryState: Equatable, Sendable {
    var stage: Int
    var load: Int
}

enum DeliveryStep: String, Sendable { case begin, reply, split, overflow }

enum DeliveryFixtureError: Error { case unknownStep, released, noSendClosure }

@MainActor
final class DeliveryLog {
    var records: [DeliveryRecord] = []
    var stepsOnMainThread: [Bool] = []
    var readStage: @MainActor () -> Int = { -1 }
    var onDelivery: @MainActor (DeliveryCommand) -> Void = { _ in }

    var commands: [DeliveryCommand] { records.map(\.command) }

    func record(_ command: DeliveryCommand) {
        records.append(DeliveryRecord(command: command, stage: readStage(), onMainThread: runsOnMainActor()))
        onDelivery(command)
    }
}

@MainActor
final class DeliveryDriver: DeliveryEffects {
    private let log: DeliveryLog

    init(log: DeliveryLog) { self.log = log }

    func open(channel: Int) { log.record(.open(channel: channel)) }
    func label(name: String, urgent: Bool) { log.record(.label(name: name, urgent: urgent)) }
    func close() { log.record(.close) }
}

@MainActor
private final class SessionHolder<Session> {
    var session: Session?
    init(_ session: Session) { self.session = session }
}

/// One connected session, with the model's action type erased so a test can run against both receiver forms.
@MainActor
struct EffectDeliverySession {
    let log: DeliveryLog
    /// The session's own `send(_:)`.
    let send: @MainActor (DeliveryStep) throws -> Void
    /// The closure the receiver was given to send an action back.
    let respond: @Sendable (DeliveryStep) async throws -> Void
    let state: @MainActor () throws -> DeliveryState
    /// Drops the only strong reference to the session.
    let release: @MainActor () -> Void
    /// Closes the session and keeps it.
    let close: @MainActor () -> Void

    init<Machine: Sendable, Action: Sendable & RawRepresentable, Effects: TransitionEffects>(
        log: DeliveryLog,
        session: TransitionEffectSession<Machine, Action, Effects>,
        respond: (@Sendable (Action) async throws -> Void)?,
        state: @escaping @MainActor (Machine) -> DeliveryState
    ) throws where Action.RawValue == String {
        guard let respond else { throw DeliveryFixtureError.noSendClosure }
        let holder = SessionHolder(session)
        self.log = log
        send = { step in
            guard let session = holder.session else { throw DeliveryFixtureError.released }
            guard let action = Action(rawValue: step.rawValue) else { throw DeliveryFixtureError.unknownStep }
            try session.send(action)
        }
        self.respond = { step in
            guard let action = Action(rawValue: step.rawValue) else { throw DeliveryFixtureError.unknownStep }
            try await respond(action)
        }
        self.state = {
            guard let session = holder.session else { throw DeliveryFixtureError.released }
            return state(session.machine)
        }
        release = { holder.session = nil }
        close = { holder.session?.close() }
        log.readStage = {
            guard let session = holder.session else { return -1 }
            return state(session.machine).stage
        }
    }
}

enum EffectReceiverForm: String, CaseIterable, Sendable {
    case protocolReceiver, enumReceiver

    @MainActor
    func connect() throws -> EffectDeliverySession {
        let log = DeliveryLog()
        switch self {
        case .protocolReceiver:
            var respond: (@Sendable (ProtocolEffectDelivery.Action) async throws -> Void)?
            let session = try ProtocolEffectDelivery.Machine.makeMachine().connect { send in
                respond = send
                return DeliveryDriver(log: log)
            }
            return try EffectDeliverySession(log: log, session: session, respond: respond) {
                DeliveryState(stage: $0.state.stage, load: $0.state.load)
            }
        case .enumReceiver:
            var respond: (@Sendable (EnumEffectDelivery.Action) async throws -> Void)?
            let session = try EnumEffectDelivery.Machine.makeMachine().connect { send in
                respond = send
                return { command in log.record(command) }
            }
            return try EffectDeliverySession(log: log, session: session, respond: respond) {
                DeliveryState(stage: $0.state.stage, load: $0.state.load)
            }
        }
    }
}

/// Whether the caller runs on the main actor. The runtime traps on a violation: the thread a main-actor job
/// runs on is not a portable sign of it.
func runsOnMainActor() -> Bool {
    MainActor.preconditionIsolated()
    return true
}
