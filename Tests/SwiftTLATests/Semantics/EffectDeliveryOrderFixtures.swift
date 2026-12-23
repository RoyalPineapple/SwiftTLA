import Foundation
import SwiftTLA
import SwiftTLAMacros

/// `begin` issues three requests around its assignment. `reply` is the response a receiver sends back.
/// `split` has two successors.
@TLAModel
struct EnumEffectDelivery {
    @Outputs
    enum Output: Hashable, Sendable {
        case open(channel: Int)
        case label(name: String, urgent: Bool)
        case close
    }

    private(set) var stage: Int = 0

    @Action mutating func begin() throws {
        try #when(stage == 0)
        outputs.open(channel: stage)
        stage = 1
        outputs.label(name: "ready", urgent: true)
        outputs.close()
    }

    @Action mutating func reply() throws {
        try #when(stage == 1)
        stage = 2
        outputs.close()
    }

    @Action mutating func split() throws {
        let close = try #oneOf(Set<Bool>([false, true]))
        if close {
            outputs.close()
        } else {
            outputs.open(channel: stage)
        }
    }
}

@TLAModel
struct AlternativeEffectCommit {
    @Outputs
    enum Output: Hashable, Sendable {
        case open(channel: Int)
        case label(name: String, urgent: Bool)
        case close
    }

    private(set) var count: Int = 0

    @Action mutating func duplicate() throws {
        try #when(count == 0)
        let first = try #oneOf(Set<Bool>([false, true]))
        if first {
            count = 7
            outputs.open(channel: count)
        } else {
            count = 7
            outputs.open(channel: count)
        }
    }
}

/// One request as the receiver saw it arrive.
struct DeliveryRecord: Equatable, Sendable {
    var command: EnumEffectDelivery.Output
    /// The session's committed `stage` when the request arrived.
    var stage: Int
    var onMainThread: Bool
}

struct DeliveryState: Equatable, Sendable {
    var stage: Int
}

enum DeliveryStep: String, Sendable { case begin, reply, split }

enum DeliveryFixtureError: Error { case unknownStep, released }

@MainActor
final class DeliveryLog {
    var records: [DeliveryRecord] = []
    var readStage: @MainActor () -> Int = { -1 }
    var onDelivery: @MainActor (EnumEffectDelivery.Output) -> Void = { _ in }

    var commands: [EnumEffectDelivery.Output] { records.map(\.command) }

    func record(_ command: EnumEffectDelivery.Output) {
        records.append(DeliveryRecord(command: command, stage: readStage(), onMainThread: runsOnMainActor()))
        onDelivery(command)
    }
}

@MainActor
private final class SessionHolder<Session> {
    var session: Session?
    init(_ session: Session) { self.session = session }
}

/// One connected session of `EnumEffectDelivery`, driven by `DeliveryStep`.
@MainActor
struct EffectDeliverySession {
    let log: DeliveryLog
    /// The session's own `send(_:)`.
    let send: @MainActor (DeliveryStep) throws -> Void
    let state: @MainActor () throws -> DeliveryState
    /// Drops the only strong reference to the session.
    let release: @MainActor () -> Void
    /// Closes the session and keeps it.
    let close: @MainActor () -> Void

    /// Connects a new `EnumEffectDelivery` machine. Its handler records each request in the log.
    static func connect() throws -> EffectDeliverySession {
        let log = DeliveryLog()
        let session = try EnumEffectDelivery.Machine.makeMachine().connect { command, _ in log.record(command) }
        return EffectDeliverySession(log: log, session: session)
    }

    private init(log: DeliveryLog, session: MachineSession<EnumEffectDelivery.Machine>) {
        let holder = SessionHolder(session)
        self.log = log
        send = { step in
            guard let session = holder.session else { throw DeliveryFixtureError.released }
            guard let action = EnumEffectDelivery.Action(rawValue: step.rawValue) else {
                throw DeliveryFixtureError.unknownStep
            }
            try session.send(action)
        }
        state = {
            guard let session = holder.session else { throw DeliveryFixtureError.released }
            return DeliveryState(stage: session.machine.state.stage)
        }
        release = { holder.session = nil }
        close = { holder.session?.close() }
        log.readStage = { holder.session?.machine.state.stage ?? -1 }
    }
}

/// Whether the caller runs on the main actor. The runtime traps on a violation: the thread a main-actor job
/// runs on is not a portable sign of it.
func runsOnMainActor() -> Bool {
    MainActor.preconditionIsolated()
    return true
}
