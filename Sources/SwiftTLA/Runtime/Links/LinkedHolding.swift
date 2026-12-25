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

        /// The member's action the message carries.
        public func action<Action>(as _: Action.Type) -> Action {
            guard let action = try? LinkedDoorSend.action(message, as: Action.self) else {
                preconditionFailure("A message sent to '\(role)' carries an action of its member.")
            }
            return action
        }

        /// The copy the message goes to, for a send through a door of a copies link (`$ms[id]?.send(...)`).
        public func copy<Member>(of _: Member.Type) -> MemberID<Member> {
            guard let number = message.copyNumber else {
                preconditionFailure("A message sent to '\(role)' names the copy it goes to.")
            }
            return MemberID(number: number)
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
