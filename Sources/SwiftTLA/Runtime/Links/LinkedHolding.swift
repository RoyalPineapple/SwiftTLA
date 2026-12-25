/// A model that holds linked members, as `_LinkedModel` drives it: each step is the author's own method, called on the
/// author's struct in place. What the method sends through a door (`$m.send(...)`) is what the step said on that link;
/// what it says through `outputs` stays in the struct's outbox (`_SaysOutputs`). The macro writes the conformance's
/// members onto the author's struct and calls these.
@_documentation(visibility: internal)
public enum _LinkedHolding {
    /// A turn of the model's own process that cannot run from where the process stands.
    public struct Declined: Error {
        public init() {}
    }

    /// One message a step sent through a door: the link's role, and the member's action it carries.
    public struct Sent: Sendable {
        public let role: String
        let message: TransitionEffectObservation

        /// The copy the message is for, on a copies link (`$ms[id]?.send(...)`), or the copy removed.
        public func copy<Model>(as _: MemberID<Model>.Type) -> MemberID<Model> {
            guard let number = message.copyNumber else { preconditionFailure("A message on '\(role)' names its copy.") }
            return MemberID(number: number)
        }

        /// Whether the message is a copy's removal (`$ms.removeValue(forKey:)`), in its place among the step's sends.
        public var removes: Bool { message.arguments.isEmpty }

        /// Where the answer goes, when the model's process awaits one: nil for a plain send.
        public var address: LinkedReturnAddress? { message.address }

        /// The member's action the message carries.
        public func action<Action>(as _: Action.Type) -> Action {
            guard let action = try? LinkedDoorSend.action(message, as: Action.self) else {
                preconditionFailure("A message sent to '\(role)' carries an action of its member.")
            }
            return action
        }
    }

    /// Runs `body`, one step written by the author, on `model`: the messages it sent through doors, in order, or nil,
    /// with `model` unchanged, when a `#when` refused it. The step runs on a copy only so that a refusal leaves the
    /// model as it was.
    public static func step<Model>(_ model: inout Model, _ body: (inout Model) throws -> Void) -> [Sent]? {
        var after = model
        let log = _AuthoredEffectLog()
        do {
            try _AuthoredEffectLog.$current.withValue(log) { try body(&after) }
        } catch {
            return nil
        }
        model = after
        return log.takeRequests().compactMap { request in
            guard LinkedDoorSend.isDoorMessage(request.output) else {
                preconditionFailure("A model with links says its outputs in its outbox.")
            }
            return Sent(role: String(request.output.baseName.dropFirst("_send_".count)), message: request.output)
        }
    }
}
