/// A holder must handle all effects of each member. For a member with no
/// effects the generated exhaustiveness check has no associated names.
public enum NoWiredEffects {
    public protocol _EveryEffect {}
}

/// A missing @Outputs handler must leave each required output name unresolved.
public protocol SystemNameMark {}

/// The formal names of a model with members, as its checker reports them and its TLA+ names them.
package enum SystemFormalNames {
    /// The built-in claim that every queue holds at most its capacity.
    package static let overfillCheckName = "NoQueueOverfill"
    /// The built-in claim that every receiver takes the message at the front of its queue: a refused message would
    /// wait for good and hold back every message behind it.
    package static let unacceptedCheckName = "NoUnacceptedMessage"
    /// A message waits and no step at all can run: decided where the search finds no successor.
    package static let stuckCheckName = "NoStuckMailbox"

    /// A member's state field under the member's role: `phone` + `state` is `phoneState`.
    package static func variableName(role: String, field: String) -> String {
        role + field.prefix(1).uppercased() + String(field.dropFirst())
    }

    /// A member's step or claim under the member's role: `phone_tapPair`.
    package static func stepName(role: String, label: String) -> String {
        // The holder's own storage has no component in a formal operation or claim path.
        role == "self" ? label : role + "_" + label
    }

    /// The step that delivers the front message of a queue: `deliver_chime_outputs`.
    package static func deliveryStepName(from sender: String, effect: String) -> String {
        "deliver_" + sender + "_" + effect
    }
}
