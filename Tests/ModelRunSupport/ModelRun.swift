import SwiftTLA

/// Runs an author's model in place, as the app runs it: each call is the author's own method on the struct, and
/// `state` is the struct itself. A test reads a field as `run.state.field` and takes a step as `try run.send(.x)`.
/// Test support only: it reads nothing but the model protocol the macro writes.
public struct ModelRun<Model: _LinkedComposable> {
    /// A step the model refused: its `#when` failed, or its process is elsewhere. Nothing was written.
    public struct Refused: Error, CustomStringConvertible {
        public let step: String
        public var description: String { "\(step) was refused" }
    }

    /// The model's state: the author's struct.
    public private(set) var state: Model

    public init(_ model: Model) { state = model }

    /// A run from each start of the model: `make` calls the author's init, once for each combination of the `#anyOf`
    /// values the struct starts from. Equal starts count once.
    public static func starts(_ make: () throws -> Model) throws -> [ModelRun] {
        var seen = Set<SwiftTLA._LinkedKey>()
        return try _everyStart(make).filter { seen.insert($0._linkedKey).inserted }.map(ModelRun.init)
    }

    /// Takes `input`, then the model's own steps until none can run, as the app does, and returns what they emitted,
    /// oldest first. Where several of the model's steps can run, one is taken at random.
    @discardableResult
    public mutating func send(_ input: Model._Input, maximumSteps: Int = 100_000) throws -> [Model._Said] {
        guard state._apply(input) else { throw Refused(step: Model._linkedName(input)) }
        var said = taken()
        var ran = 0
        while let turn = state._turnList.filter({ turn in
            var copy = state
            return copy._take(turn)
        }).randomElement() {
            guard ran < maximumSteps else { throw Refused(step: "step \(ran + 1) of at most \(maximumSteps)") }
            _ = state._take(turn)
            said += taken()
            ran += 1
        }
        return said
    }

    /// Takes the process step that `input` names and returns what it emitted, oldest first.
    @discardableResult
    public mutating func step(_ input: Model._Input) throws -> [Model._Said] {
        let name = Model._linkedName(input)
        for turn in state._turnList where Model._linkedName(turn) == name && state._take(turn) { return taken() }
        throw Refused(step: name)
    }

    /// Takes the model's one possible process step again and again until none can run, and returns how many ran.
    /// Throws when two steps could run, or when `maximumSteps` ran and another still could.
    @discardableResult
    public mutating func runToCompletion(maximumSteps: Int = 100_000) throws -> Int {
        var ran = 0
        while true {
            let runnable = state._turnList.filter { turn in
                var copy = state
                return copy._take(turn)
            }
            guard let turn = runnable.first else { return ran }
            guard runnable.count == 1 else { throw Refused(step: "one of \(runnable.map(Model._linkedName))") }
            guard ran < maximumSteps else { throw Refused(step: "step \(ran + 1) of at most \(maximumSteps)") }
            _ = state._take(turn)
            _ = taken()
            ran += 1
        }
    }

    /// Whether `input`, or the process step it names, can run now. Nothing is written.
    public func isEnabled(_ input: Model._Input) -> Bool {
        var copy = state
        if copy._apply(input) { return true }
        let name = Model._linkedName(input)
        return state._turnList.contains { turn in
            var copy = state
            return Model._linkedName(turn) == name && copy._take(turn)
        }
    }

    /// The state as the export writes it.
    public var formal: TLAValue { state._linkedFormal }

    /// One variable of the state, by its export name, as the export writes it.
    public func formal(_ variable: String) -> TLAValue? {
        guard case .record(let record) = formal else { return nil }
        return record.value(named: variable)
    }

    /// Every state one step away, with the step's export name: each of `inputs` the model takes, then each turn.
    public func successors(over inputs: [Model._Input]) -> [(step: String, state: Model)] {
        var found: [(step: String, state: Model)] = []
        for input in inputs {
            var next = state
            if next._apply(input) { next._said = []; found.append((Model._linkedName(input), next)) }
        }
        for turn in state._turnList {
            var next = state
            if next._take(turn) { next._said = []; found.append((Model._linkedName(turn), next)) }
        }
        return found
    }

    private mutating func taken() -> [Model._Said] {
        defer { state._said = [] }
        return state._said
    }
}

extension ModelRun where Model: _InputDomain {
    /// Every input the model takes in this state: each action with each argument in its `@In` values.
    public func inputs() throws -> [Model._Input] {
        var inputs: [Model._Input] = []
        try state._visitInputs { inputs.append($0) }
        return inputs
    }

    /// The inputs that can run now, in the order `inputs` lists them.
    public func enabledInputs() throws -> [Model._Input] { try inputs().filter(isEnabled) }
}
