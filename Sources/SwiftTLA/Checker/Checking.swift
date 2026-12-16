/// Values supplied when a generated model evaluates a predicate during checking.
public enum Checking {
    /// The one-based level of the current state, including the initial state at level one.
    public static var level: Int {
        preconditionFailure("Checking.level is available only in the model checker.")
    }
}
