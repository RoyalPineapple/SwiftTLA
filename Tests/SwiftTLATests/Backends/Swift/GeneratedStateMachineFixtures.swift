import SwiftTLA
import SwiftTLAMacros

/// Formal action names that are not Swift identifiers, one that collides with another once sanitized, and one named
/// like the compiler's terminal action. The formal export renames each to a distinct TLA+ name.
@TLAModel(named: "SanitizedActionModel")
struct SanitizedActionModel {
    var value: Int = 0

    @Action("procedure.work.enter") mutating func procedure_work_enter() {
        value = 1
    }

    @Action("procedure_work_enter") mutating func procedure_work_enter_2() {
        value = 2
    }

    @Action("step-2") mutating func step_2() {
        value = 3
    }

    // swiftlint:disable:next identifier_name
    @Action("Terminating") mutating func Terminating() {
        value = 4
    }
}

/// The generated machine declares members of its own; an action named `toInvocation` must not collide with them.
@TLAModel(named: "InvocationNamedActionModel")
struct InvocationNamedActionModel {
    var value: Int = 0

    @Action("toInvocation") mutating func toInvocation() {
        value = 1
    }
}

/// Two fair processes share one counter and each increments it while it is below 2.
@TLAModel(named: "GeneratedAlgorithmCounter")
struct GeneratedAlgorithmCounter {
    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case left
        case right

        static var defaultValue: Self { .left }
        static let finiteValues = allCases
    }

    var count: Int = 0

    @Process("generatedAlgorithmCounter", label: "GeneratedAlgorithmCounter", fairness: .weak)
    static func run(@In(Node.allCases) process: Node) async throws {
        while try await increment(process) {}
    }

    // One step of the loop: below 2 it increments and stays in the loop; otherwise it leaves the loop.
    mutating func increment(_ process: Node) throws -> Bool {
        if count < 2 {
            try require(count < 2)
            assert(count >= 0)
            count += 1
            return true
        } else {
            return false
        }
    }
}

/// `advance` counts up to 2 and then wraps to 0; each start in 0...2 is an initial state.
@TLAModel(named: "SeededCounterMachine")
struct SeededCounterMachine {
    var value: Int = anyOf(0...2)

    @Action("advance") mutating func advance() throws {
        if try oneOf(Set([true, false])) {
            try require(value < 2)
            value += 1
        } else {
            try require(value == 2)
            value = 0
        }
    }
}

/// The process population is the single identifier 1.
@TLAModel(named: "GeneratedRestrictedProcessDomain")
struct GeneratedRestrictedProcessDomain {
    var count: Int = 0

    @Process("generatedRestrictedProcessDomain", label: "GeneratedRestrictedProcessDomain")
    static func run(@In(Set<Int>([1])) process: Int) async throws {
        try await increment(process)
    }

    mutating func increment(_ process: Int) {
        count += 1
    }
}

@TLAModel(named: "GeneratedSequentialCounter")
struct GeneratedSequentialCounter {
    var count: Int = 0

    @Process("generatedSequentialCounter", label: "GeneratedSequentialCounter")
    static func run() async throws {
        try await increment()
        try await finish()
    }

    mutating func increment() {
        let nextCount = count + 1
        count = nextCount
    }

    // The last turn changes nothing; the process then finishes.
    mutating func finish() throws {
        try require(true)
    }
}

@TLAModel(named: "GeneratedSavedValueSwap")
struct GeneratedSavedValueSwap {
    var left: Int = 1
    var right: Int = 2

    @Process("generatedSavedValueSwap", label: "GeneratedSavedValueSwap")
    static func run() async throws {
        try await swap()
    }

    mutating func swap() {
        let originalLeft = left
        left = right
        right = originalLeft
    }
}

/// `choose` picks one of two pairs, so it has two successors.
@TLAModel(named: "GeneratedPairPattern")
struct GeneratedPairPattern {
    var selected: Int = 0

    @Process("generatedPairPattern", label: "GeneratedPairPattern")
    static func run() async throws {
        try await choose()
    }

    mutating func choose() throws {
        let pair = try oneOf(Set([Pair(first: 1, second: true), Pair(first: 2, second: false)]))
        assert(pair.first == 1 || !pair.second)
        selected = pair.first
    }
}

/// Both choices of `choose` write the same value, so the step has one successor.
@TLAModel(named: "GeneratedDuplicateSuccessor")
struct GeneratedDuplicateSuccessor {
    var selected: Int = 0

    @Process("generatedDuplicateSuccessor", label: "GeneratedDuplicateSuccessor")
    static func run() async throws {
        try await choose()
    }

    mutating func choose() throws {
        let choice = try oneOf(Set([1, 2]))
        try require(choice >= 1)
        selected = 1
    }
}

@TLAModel(named: "GeneratedRangeInitializedAlgorithm")
struct GeneratedRangeInitializedAlgorithm {
    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case clock

        static var defaultValue: Self { .clock }
        static let finiteValues = allCases
    }

    var hour: Int = anyOf(1...3)

    @Process("generatedRangeInitializedAlgorithm", label: "GeneratedRangeInitializedAlgorithm")
    static func run(@In(Node.allCases) process: Node) async throws {
        try await advance(process)
    }

    mutating func advance(_ process: Node) throws {
        try require(hour < 3)
        hour += 1
    }
}

@TLAModel(named: "GeneratedIntegerChoice")
struct GeneratedIntegerChoiceAlgorithm {
    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case only

        static var defaultValue: Self { .only }
        static let finiteValues = allCases
    }

    var selected: Int = 0

    @Process("generatedIntegerChoice", label: "GeneratedIntegerChoice")
    static func run(@In(Node.allCases) process: Node) async throws {
        try await choose(process)
    }

    mutating func choose(_ process: Node) throws {
        let value = try oneOf(1...3)
        selected = value
    }
}

/// Each process has its own `count` and one turn that changes nothing.
@TLAModel(named: "GeneratedProcessLocalInvariant")
struct GeneratedProcessLocalInvariant {
    enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case left
        case right

        static var defaultValue: Self { .left }
        static let finiteValues = allCases
    }

    // Each process's own count, a PlusCal process variable.
    @Control var count: [Node: Int] = [Node.left: 0, Node.right: 0]

    @Process("generatedProcessLocalInvariant", label: "GeneratedProcessLocalInvariant")
    static func run(@In(Node.allCases) process: Node) async throws {
        try await receive(process)
    }

    mutating func receive(_ process: Node) throws {
        try require(true)
    }

    @Invariant("LocalCount") var localCount: Bool {
        Node.allCases.allSatisfy { node in count[node]! == 0 }
    }

    @Invariant("ControlLocation") var controlLocation: Bool {
        Node.allCases.allSatisfy { node in position(of: node) == .receive || isFinished(of: node) }
    }
}

/// `mirrors` starts from the chosen `seed`: the left node is active exactly when the seed is true.
@TLAModel(named: "GeneratedDependentInitialAlgorithm")
struct GeneratedDependentInitialAlgorithm {
    enum Node: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case left
        case right

        static var defaultValue: Self { .left }
        static let finiteValues = allCases
    }

    enum Phase: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case active
        case inactive

        static var defaultValue: Self { .active }
        static let finiteValues = allCases
    }

    var seed: Bool
    var mirrors: FormalDictionary<Node, Phase>

    init() {
        seed = anyOf(Set([false, true]))
        mirrors = [Node.left: seed ? Phase.active : Phase.inactive, Node.right: Phase.inactive]
    }

    @Process("generatedDependentInitialAlgorithm", label: "GeneratedDependentInitialAlgorithm")
    static func run(@In(Node.allCases) process: Node) async throws {
        try await stop(process)
    }

    // The turn changes nothing; its process then finishes.
    mutating func stop(_ process: Node) throws {
        try require(true)
    }
}

/// The state variable `pc` takes the name the process's control variable would have, so the control variable is
/// renamed `pc_1`.
@TLAModel(named: "GeneratedAlgorithmMachine")
struct GeneratedAlgorithmMachine {
    var pc: Int = 1

    @Process("generatedAlgorithmMachine", label: "GeneratedAlgorithmMachine")
    static func run() async throws {
        try await tick()
    }

    mutating func tick() {
        if pc < 12 {
            pc += 1
        } else {
            pc = 1
        }
    }

    @Invariant("valid") var valid: Bool { pc >= 1 && pc <= 12 }
}

@TLAModel(named: "SingleParameterActionMachine")
struct SingleParameterActionMachine {
    var value: Int = 0

    @Action("select") mutating func select(@In(Set([1, 2])) choice: Int) {
        value = 1
    }
}

@TLAModel(named: "ThreeParameterActionMachine")
struct ThreeParameterActionMachine {
    var value: Int = 0

    @Action("transfer") mutating func transfer(
        @In(Set([1, 2])) source: Int, @In(Set([10, 20])) destination: Int, @In(Set([100, 200])) amount: Int
    ) {
        value = 1
    }
}

@TLAModel(named: "EndToEndThreeParameterActionMachine")
struct EndToEndThreeParameterActionMachine {
    var value: Int = 0

    @Action("transfer") mutating func transfer(
        @In(Set([1, 2])) source: Int, @In(Set([10, 20])) destination: Int, @In(Set([100, 200])) amount: Int
    ) {
        value = source + destination + amount
    }
}

@TLAModel(named: "NestedComposedCounter")
struct NestedComposedCounter: Sendable {
    var count: Int = 0

    @Action("advance") mutating func advance() throws {
        try require(count < 2)
        count += 1
    }
}
