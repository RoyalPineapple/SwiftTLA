/// Writes what a check and a machine need to run this struct: the list of its actions, invariants and turns, the
/// position of its processes, and for each turn the static async method that a process function awaits.
///
/// A process function is static, so `try await accumulate()` inside it is a call of that static method, not of the
/// model's own `accumulate()`. The static method tells the library where the process waits. The library runs the
/// model's own method as the step.
@attached(member, names: named(control))
@attached(memberAttribute)
@attached(extension, conformances: DirectModel, DirectProcessModel, names: arbitrary)
public macro DirectlyChecked() = #externalMacro(module: "SwiftTLADirectPlugin", type: "DirectlyCheckedMacro")

/// Marks a mutating method as an action.
@attached(peer)
public macro Action() = #externalMacro(module: "SwiftTLADirectPlugin", type: "MarkerMacro")

/// The values an action parameter ranges over, written on the parameter: `@In(0...2) ballot: Int`, or a property of
/// the model by key path, `@In(\Self.pending) message: Message`. A check runs the action once for each value, read
/// from the state the action starts in. A Bool or CaseIterable parameter needs none. Inside the action the parameter
/// is its plain value.
@propertyWrapper
public struct In<Value> {
    public var wrappedValue: Value

    public init<Values: Sequence>(wrappedValue: Value, _ values: Values) where Values.Element == Value {
        self.wrappedValue = wrappedValue
    }

    public init<Model, Values: Sequence>(wrappedValue: Value, _ values: KeyPath<Model, Values>) where Values.Element == Value {
        self.wrappedValue = wrappedValue
    }
}

/// Marks a computed Bool property as an invariant.
@attached(peer)
public macro Invariant() = #externalMacro(module: "SwiftTLADirectPlugin", type: "MarkerMacro")

/// Marks a static async function as the model's one process.
@attached(peer)
public macro Process() = #externalMacro(module: "SwiftTLADirectPlugin", type: "MarkerMacro")

/// Marks a static async function as a process that runs once for each element of the collection at `each`.
@attached(peer)
public macro Process(each: AnyKeyPath) = #externalMacro(module: "SwiftTLADirectPlugin", type: "MarkerMacro")

/// Marks a static async function as a procedure that a process function or another procedure calls.
@attached(peer)
public macro Procedure() = #externalMacro(module: "SwiftTLADirectPlugin", type: "MarkerMacro")

/// What a turn returns when it can stay unfinished.
public enum Progress<Value: Sendable>: Sendable {
    /// The turn did not finish. Its writes land and the process awaits it again.
    case pending
    /// The turn finished with this value.
    case completed(Value)
}

extension Progress where Value == Void {
    /// The turn finished.
    public static func completed() -> Self { .completed(()) }
}
