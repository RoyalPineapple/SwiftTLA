import Testing
@testable import SwiftTLA

/// The machine loads each state it holds into the author's struct without running the author's `init`: `init` only says
/// where the model starts.
@Suite("Loading a state into the author's struct")
struct AuthoredStateLoadingTests {
    @Test("A nested deterministic choice in init selects one key for each enumerated start")
    func choiceInStartRecord() throws {
        let starts = try ChosenStartRecord.initialMachines(configuration: .init(keys: [4, 1, 3]))
        #expect(starts.map(\.order) == [2, 1])
        #expect(starts.map(\.entry.key) == [3, 3])
    }

    @Test("A selected start loads without running the author's faulting choice")
    func selectedOfferStart() throws {
        let config = CheckedOfferStart.Configuration(order: [1, 0])
        let selected = try CheckedOfferStart(validating: .init(order: [1, 0], prefix: 0, value: Int.max), configuredWith: config)
        #expect(selected.prefix == 0 && selected.value == Int.max)
    }

    #if os(macOS) || os(Linux)
    // The author's start overflows for prefix 1. The check traps there, as it would in a step, whether the faulting
    // choice comes first or after a good start, and never returns the starts.
    @Test("An overflowing first choice stops the start")
    func firstOfferFault() async {
        await #expect(processExitsWith: .failure) {
            _ = try? CheckedOfferStart.initialMachines(configuration: .init(order: [1, 0]))
        }
    }

    @Test("An overflowing later choice stops the start after a good one")
    func laterOfferFault() async {
        await #expect(processExitsWith: .failure) {
            _ = try? CheckedOfferStart.initialMachines(configuration: .init(order: [0, 1]))
        }
    }
    #endif

    #if os(macOS) || os(Linux)
    // Running `init` again with every choice at its first value divides by zero and stops the process, so each check runs
    // in a child process and passes only when the child exits normally.
    @Test("A step and a claim from a good state do not run the author's init")
    func stepsFromStateWhoseInitFails() async {
        await #expect(processExitsWith: .success) {
            AuthoredStateLoadingTests.stepFromDividingStart()
        }
    }

    @Test("A process step and a claim load the control field and the position without the author's init")
    func processStepsFromStateWhoseInitFails() async {
        await #expect(processExitsWith: .success) {
            AuthoredStateLoadingTests.stepProcessFromDividingStart()
        }
    }
    @Test("Supplying a saved value bypasses the default in both the record and the loaded model")
    func suppliedValueSkipsDefault() async {
        await #expect(processExitsWith: .success) {
            for value in [17, -4] {
                let state = MissingStartPair.MissingStartElement(value: value)
                precondition(state.satisfies(.nonnegative) == (value >= 0))
                var restored = MissingStartPair.MissingStartElement._ownedModel(state)
                precondition(restored.storedValue() == value && restored.nonnegative == (value >= 0))
                restored.clear()
                precondition(restored.storedValue() == 0 && restored.nonnegative)
            }
        }
    }

    @Test("A saved holder loads each occurrence of a trapping leaf without running either constructor")
    func ownedValuesSkipDefaults() async {
        await #expect(processExitsWith: .success) {
            let state = MissingStartPair.OwnedState(first: .init(value: 17), second: .init(value: -4))
            let restored = _CheckedSubject<MissingStartPair>._ownedModel(state)
            precondition(restored.first.storedValue() == 17 && restored.second.storedValue() == -4)
            let saved = _CheckedSubject<MissingStartPair>._ownedState(restored)
            precondition(saved.first.storedValue() == 17 && saved.second.storedValue() == -4)
        }
    }

    @Test("A real holder start still constructs its trapping child")
    func ownedInitialDefaultFault() async throws {
        let child = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = MissingStartPair()
        }
        let output = String(decoding: child.standardErrorContent, as: UTF8.self)
        #expect(output.contains("Index out of range"))
    }

    @Test("Actual construction still evaluates the invalid default")
    func initialDefaultFault() async throws {
        let child = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = MissingStartPair.MissingStartElement()
        }
        let output = String(decoding: child.standardErrorContent, as: UTF8.self)
        #expect(output.contains("Index out of range"))
    }
    #endif

    /// Steps from the good start and reads its claims. Any thrown error or wrong value stops the process.
    fileprivate static func stepFromDividingStart() {
        do {
            let machineStart = try DividingStartModel(validating: .init(divisor: 1, quotient: 1, steps: 0))
            precondition(machineStart == .init(divisor: 1, quotient: 1, steps: 0))
            var machine = machineStart
            let initial = try machine.violatedInvariants(atLevel: 1)
            precondition(initial.isEmpty)
            try machine.step(.step)
            precondition(machine == .init(divisor: 1, quotient: 1, steps: 1))
            let after = try machine.violatedInvariants(atLevel: 2)
            precondition(after.isEmpty)
        } catch {
            preconditionFailure("\(error)")
        }
    }

    /// Runs the process from the good start to its end and reads its claims at each state.
    fileprivate static func stepProcessFromDividingStart() {
        do {
            let machineStart = try DividingStartProcessModel(validating: .init(divisor: 1, quotient: 1, visits: 0))
            precondition(machineStart.divisor == 1 && machineStart.quotient == 1 && machineStart.visits == 0)
            let saved = try machineStart.formalProjection(of: machineStart.snapshot)
            guard var machine = try DividingStartProcessModel._recordedInitial(saved) else {
                preconditionFailure("Missing selected process start")
            }
            precondition(machine.snapshot == machineStart.snapshot)
            precondition(machine.position == .arrive)
            for (level, action) in [DividingStartProcessModel.Action.arrive, .depart].enumerated() {
                let violated = try machine.violatedInvariants(atLevel: level + 1)
                precondition(violated.isEmpty)
                try machine.step(action)
                precondition(machine.visits == level + 1)
                precondition(machine.position == (level == 0 ? .depart : .finished))
                if level == 0 {
                    let advanced = try machine.formalProjection(of: machine.snapshot)
                    // Same user-visible values as the legal start, but the wrong saved program counter.
                    let stale = try TLAStateProjection(validating: advanced.entries.map { field in
                        field.token.description == "visits" ? .init(token: field.token, value: .int(0)) : field
                    })
                    precondition(stale != saved && stale != advanced)
                    let invalid = try DividingStartProcessModel._recordedInitial(stale)
                    precondition(invalid == nil)
                }
            }
            let finished = try machine.violatedInvariants(atLevel: 3)
            precondition(finished.isEmpty)
        } catch {
            preconditionFailure("\(error)")
        }
    }
}
