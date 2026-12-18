import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Typed action families in struct fairness declarations")
struct StructFairnessTests {
    private let fixture = "StructFairnessFixtures.swift"

    @Test("The SwiftTLAMacros qualifier preserves weak fairness of Next")
    func qualifiedFairness() throws {
        let plain = try StructNextFairCountdown.Machine.makeMachine(configuration: .init(start: 0))
        let qualified = try QualifiedNextFairCountdown.Machine.makeMachine(configuration: .init(start: 0))
        let expected = try plain.fairnessConditions()
        let actual = try qualified.fairnessConditions()
        #expect(expected.count == 1)
        #expect(actual.map(\.name) == expected.map(\.name))
        #expect(actual.map(\.isStrong) == [false])
        #expect(actual.first?.matches(.tick) == true)

        let plainRun = StructNextFairCountdown.Machine.ValidationScenario.run("Countdown",
            configuration: .init(start: 3), checking: [.Done], deadlock: nil)
        let qualifiedRun = QualifiedNextFairCountdown.Machine.ValidationScenario.run("Countdown",
            configuration: .init(start: 3), checking: [.Done], deadlock: nil)
        let plainGraph = try plainRun.explore(maximumStates: 10)
        let qualifiedGraph = try qualifiedRun.explore(maximumStates: 10)
        #expect(plainGraph.temporalResults[.Done]?.status == .satisfied)
        #expect(qualifiedGraph.temporalResults[.Done]?.status == .satisfied)
        let plainModel = try compiledFixture(StructNextFairCountdown.self, in: "StructModelFixtures.swift")
        let qualifiedModel = try compiledFixture(QualifiedNextFairCountdown.self, in: "StructModelFixtures.swift")
        let plainWF = try plainModel.render(validation: plainRun).tlaBundle.tla.split(separator: "\n").filter { $0.contains("WF_") }
        let qualifiedWF = try qualifiedModel.render(validation: qualifiedRun).tlaBundle.tla.split(separator: "\n").filter { $0.contains("WF_") }
        #expect(!plainWF.isEmpty)
        #expect(qualifiedWF == plainWF)
    }

    @Test("A foreign qualifier cannot silently drop a fairness declaration")
    func rejectForeignFairness() {
        let source = """
        @TLAModel struct Foreign {
            var n = 0
            @TLAName("Inc") @Action mutating func inc() { n += 1 }
            @Other.Fairness var progress: FairnessRule<Action> { .weak(.next) }
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Foreign")
            Issue.record("Expected an unsupported fairness qualifier")
        } catch {
            #expect(String(describing: error).contains("@SwiftTLAMacros.Fairness"))
        }
    }

    @Test("The first argument selects a process and the remaining payload is existential")
    func processGroup() throws {
        let spec = try syntaxSource(FairGroup.self, in: fixture)
        #expect(spec.fairness == [
            .strongFairnessEachActionGroup(["Take", "Drop"]),
            .weakFairnessActionGroup(["Take", "Drop"])
        ])
        let configuration = FairGroup.Configuration(seats: [1, 2])
        let machine = try FairGroup.Machine.makeMachine(configuration: configuration)
        let conditions = try machine.fairnessConditions()
        #expect(conditions.count == 3)
        let first = try #require(conditions.first { $0.isStrong && $0.matches(.drop(seat: 1)) })
        #expect(first.matches(.take(seat: 1, active: true)))
        #expect(first.matches(.take(seat: 1, active: false)))
        #expect(!first.matches(.take(seat: 2, active: true)))
        let combined = try #require(conditions.first { !$0.isStrong })
        #expect(combined.matches(.take(seat: 1, active: true)))
        #expect(combined.matches(.drop(seat: 2)))
        let tla = try compiledFixture(FairGroup.self, in: fixture).render(configuration: configuration).tlaBundle.tla
        #expect(tla.contains("SF_"))
        #expect(tla.contains("WF_"))
    }

    @Test("Selecting an exclusion changes the per-seat group and keeps the global obligation")
    func selectedProfile() throws {
        let config = FairGroup.Configuration(seats: [1, 2])
        let machine = try FairGroup.Machine.makeMachine(configuration: config)
        let run = FairGroup.Machine.ValidationScenario.run("Reduced", configuration: config,
            checking: [], fairness: .onlyTake)
        let selected = try run.fairnessConditions(on: machine)
        #expect(selected.count == 3)
        #expect(selected.filter { $0.isStrong }.allSatisfy { !$0.matches(.drop(seat: 1)) })
        #expect(selected.contains { !$0.isStrong && $0.matches(.drop(seat: 1)) })
        #expect(try machine.fairnessConditions().contains { $0.isStrong && $0.matches(.drop(seat: 1)) })
    }

    @Test("A return progresses one client, a crash changes the projection without preserving the guard")
    func projectedProgress() throws {
        let machine = try FairProjection.Machine.makeMachine()
        let conditions = try machine.fairnessConditions()
        #expect(conditions.count == 3)
        let returns = conditions.filter { !$0.matches(.crash) }
        #expect(returns.count == 2)
        var returned = machine
        try returned.send(.giveBack(client: .left))
        var changed = 0
        for condition in returns {
            #expect(condition.matches(.giveBack(client: .right)))
            let changes = try #require(condition.changes)
            if try changes(machine.snapshot, returned.snapshot) { changed += 1 }
        }
        #expect(changed == 1)
        let normal = try #require(conditions.first { $0.matches(.crash) })
        let progresses = try #require(normal.changes)
        #expect(try progresses(machine.snapshot, returned.snapshot))
        var crashed = machine
        try crashed.send(.crash)
        #expect(try !progresses(machine.snapshot, crashed.snapshot))
    }

    @Test("A group cannot change a seat, repeat an action or mix populations", arguments: [
        ".strong(anyOf: [.take(seat: seat + 1)])",
        ".weak(anyOf: [.take(seat: seat), .take(seat: seat)])",
        ".strong(anyOf: [.drop(seat: seat)])",
        ".weak(anyOf: [.take])"
    ])
    func rejectsWrongProcess(rule: String) {
        let source = """
        @TLAModel struct Bad {
            var value = 0
            @TLAName("Take") @Action mutating func take(@In(1...2) seat: Int) { value = seat }
            @TLAName("Drop") @Action mutating func drop(@In(1...3) seat: Int) { value = seat }
            @Fairness func progress(@In(1...2) seat: Int) -> FairnessRule<Action> { \(rule) }
        }
        """
        #expect(throws: SourceParseDiagnostic.self) {
            _ = try CompiledModel(source: source, declarationNamed: "Bad")
        }
    }

    /// The message a model's rejection carries, or nil when the model compiles.
    private func rejection(_ source: String, model: String) -> String? {
        do {
            _ = try CompiledModel(source: source, declarationNamed: model)
            return nil
        } catch {
            return String(describing: error)
        }
    }

    private static func family(mark: String, extra: String = "", restMark: String = "") -> String {
        """
        @TLAModel struct FairFamily {
            var value = 0
            var members: ClosedRange<Int> { 1...2 }

            \(mark)@Process("Visits")
            static func visit(@In(\\Self.members) member: Int) async throws {
                while true {
                    try await rest(member)
                    try await work(member)
                }
            }

            \(restMark)@Step func rest(_ member: Int) {}
            @Step mutating func work(_ member: Int) { value = member }
            \(extra)
        }
        """
    }

    @Test("@Fair on a family's @Process makes each member fair over its steps, without the @Unfair ones", arguments: [
        ("@Fair ", AlgorithmFairness.weak, [String]()),
        ("@Fair(.strong) ", AlgorithmFairness.strong, [String]()),
        ("@Fair ", AlgorithmFairness.weak, ["rest"]),
        ("@Fair(.strong) ", AlgorithmFairness.strong, ["rest"])
    ])
    func processFairness(mark: String, policy: AlgorithmFairness, excluded: [String]) throws {
        let source = Self.family(mark: mark, restMark: excluded.isEmpty ? "" : "@Unfair ")
        let spec = try CompiledModel(source: source, declarationNamed: "FairFamily").parsedSpecification
        let processes = spec.sourceAlgorithms.flatMap(\.model.processes)
        try #require(processes.count == 1)
        #expect(processes[0].fairness == policy)
        #expect(processes[0].fairnessExcludedLabels == excluded.map { AlgorithmLabelModel(name: $0) })
        #expect(spec.fairness.isEmpty)
        // Two turns per member: an excluded turn leaves one in the member's group.
        let lowered = try spec.loweredSourceModel().fairness
        try #require(lowered.count == 1)
        switch (policy, lowered[0]) {
        case (.weak, .weakFairnessEachActionGroup(let names)), (.strong, .strongFairnessEachActionGroup(let names)):
            #expect(names.count == 2 - excluded.count)
        default:
            Issue.record("Expected one obligation per member, found \(lowered[0])")
        }
    }

    @Test("A family's @Fair is plain or strong; the old argument shows the mark", arguments: [
        ("@Fair(.each) ", "", "On a @Process function, @Fair takes nothing or `.strong`"),
        ("@Fair(on: \\Self.value) ", "", "On a @Process function, @Fair takes nothing or `.strong`"),
        ("@Fair @Fair ", "", "Write @Fair once on a declaration."),
        ("", "@Process(\"Visits\", fairness: .weak)",
         "Write fairness as a mark on the process, not as an argument: `@Fair @Process(\"Visits\")`."),
        ("", "@Process(\"Visits\", fairness: .strong)",
         "Write fairness as a mark on the process, not as an argument: `@Fair(.strong) @Process(\"Visits\")`.")
    ])
    func rejectsProcessFairness(mark: String, attribute: String, message: String) {
        var source = Self.family(mark: mark)
        if !attribute.isEmpty { source = source.replacingOccurrences(of: "@Process(\"Visits\")", with: attribute) }
        let reason = rejection(source, model: "FairFamily")
        #expect(reason?.contains(message) == true, "\(reason ?? "accepted")")
    }

    @Test("@Unfair marks only a step of a fair family, and a step takes no @Fair", arguments: [
        ("", "@Unfair ", "", "@Unfair leaves a step out of its process's fairness, and this process is not fair."),
        ("@Fair ", "@Fair ", "", "Only @Unfair is accepted on a step."),
        ("@Fair ", "", "@Unfair @TLAName(\"Reset\") @Action mutating func reset() { value = 0 }", "Put @Unfair on a step of a @Fair process family"),
        ("@Fair ", "", "@Fair var twice: Int { value * 2 }", "Put @Fair on an @Action method, the @Process function or the @TLAModel struct.")
    ])
    func rejectsMarkPlacement(mark: String, restMark: String, extra: String, message: String) {
        let reason = rejection(Self.family(mark: mark, extra: extra, restMark: restMark), model: "FairFamily")
        #expect(reason?.contains(message) == true, "\(reason ?? "accepted")")
    }

    @Test("A single process cannot be fair by itself", arguments: [
        "@Fair @Process(\"Count\")", "@Process(\"Count\", fairness: .weak)"
    ])
    func rejectsSingleProcessFairness(attribute: String) {
        let source = """
        @TLAModel struct FairSingle {
            var value = 0
            \(attribute)
            static func count() async throws {
                while true { try await step() }
            }
            @Step mutating func step() { value = 1 - value }
        }
        """
        let reason = rejection(source, model: "FairSingle")
        #expect(reason?.contains("A single process cannot be fair by itself. Put @Fair on the model struct for fairness of "
            + "every step: `@Fair @TLAModel struct FairSingle`.") == true, "\(reason ?? "accepted")")
    }

    @Test("@Fair on the model struct is fairness of the whole next step, also beside a fair family", arguments: [
        ("@Fair ", FairnessCondition.weakFairnessNext),
        ("@Fair(.strong) ", FairnessCondition.strongFairnessNext)
    ])
    func modelFairness(mark: String, condition: FairnessCondition) throws {
        let source = mark + Self.family(mark: "@Fair ")
        let spec = try CompiledModel(source: source, declarationNamed: "FairFamily").parsedSpecification
        #expect(spec.fairness == [condition])
        #expect(spec.sourceAlgorithms.flatMap(\.model.processes).map(\.fairness) == [.weak])
    }

    @Test("On the model struct @Fair takes nothing or .strong", arguments: ["@Fair(.each) ", "@Fair(on: \\Self.value) "])
    func rejectsModelFairnessArguments(mark: String) {
        let reason = rejection(mark + Self.family(mark: ""), model: "FairFamily")
        #expect(reason?.contains("On the model struct, @Fair takes nothing or `.strong`") == true, "\(reason ?? "accepted")")
    }

    @Test("A process family's fairness is @Fair on its @Process, not @Fairness", arguments: [
        (".weakForEachProcess(excluding: [])", "`@Fair @Process(\"Name\")`"),
        (".strongForEachProcess(excluding: [.rest])", "`@Fair(.strong) @Process(\"Name\")`")
    ])
    func rejectsProcessFairnessRule(rule: String, replacement: String) {
        let source = Self.family(mark: "", extra: "@Fairness var progress: FairnessRule<Action> { \(rule) }")
        let reason = rejection(source, model: "FairFamily")
        #expect(reason?.contains("Write a process family's fairness as a mark on the process: \(replacement)") == true,
            "\(reason ?? "accepted")")
    }

    private static func oneAction(mark: String = "", attribute: String = "@TLAName(\"Inc\") @Action", extra: String = "") -> String {
        """
        @TLAModel struct OneAction {
            var n = 0
            \(mark)\(attribute) mutating func inc(@In(1...2) by: Int) throws {
                try require(n < 2)
                n += by
            }
            \(extra)
        }
        """
    }

    @Test("@Fair on an action lowers to the condition fairness: lowered", arguments: [
        ("@Fair ", FairnessCondition.weakFairness("Inc")),
        ("@Fair(.strong) ", FairnessCondition.strongFairness("Inc")),
        ("@Fair(.each) ", FairnessCondition.weakFairnessEachAction("Inc")),
        ("@Fair(.strong, .each) ", FairnessCondition.strongFairnessEachAction("Inc")),
        ("@SwiftTLAMacros.Fair ", FairnessCondition.weakFairness("Inc"))
    ])
    func actionFairness(mark: String, condition: FairnessCondition) throws {
        let spec = try CompiledModel(source: Self.oneAction(mark: mark), declarationNamed: "OneAction").parsedSpecification
        #expect(spec.fairness == [condition])
    }

    @Test("@Fair(on:) counts only steps that change a model property", arguments: [
        ("@Fair(on: \\Self.n) ", false), ("@Fair(.strong, on: \\Self.n) ", true)
    ])
    func projectedActionFairness(mark: String, strong: Bool) throws {
        let spec = try CompiledModel(source: Self.oneAction(mark: mark), declarationNamed: "OneAction").parsedSpecification
        try #require(spec.fairness.count == 1)
        switch spec.fairness[0] {
        case .projected(.weakFairness("Inc"), _) where !strong, .projected(.strongFairness("Inc"), _) where strong: break
        default: Issue.record("Expected projected fairness of Inc, found \(spec.fairness[0])")
        }
    }

    @Test("An action's old fairness arguments and a misused @Fair are rejected with the mark to write", arguments: [
        ("", "@TLAName(\"Inc\") @Action(fairness: .weak)", "`@Fair @Action`"),
        ("", "@TLAName(\"Inc\") @Action(fairness: .strongForEach)", "`@Fair(.strong, .each) @Action`"),
        ("", "@TLAName(\"Inc\") @Action(fairness: .weak, on: \\Self.n)", "`@Fair(on: \\Self.n) @Action`"),
        ("@Fair(.each, .each) ", "@TLAName(\"Inc\") @Action", "@Fair takes nothing, `.strong`, `.each` or `.strong, .each`"),
        ("@Fair(.weak) ", "@TLAName(\"Inc\") @Action", "@Fair takes nothing, `.strong`, `.each` or `.strong, .each`"),
        ("", "@Action(\"Inc\")", "Name the action by its method. Write `@TLAName(\"Inc\")` to give it another name in TLA+.")
    ])
    func rejectsActionFairness(mark: String, attribute: String, message: String) {
        let reason = rejection(Self.oneAction(mark: mark, attribute: attribute), model: "OneAction")
        #expect(reason?.contains(message) == true, "\(reason ?? "accepted")")
    }

    @Test(".each needs an action parameter")
    func rejectsEachWithoutParameters() {
        let source = Self.oneAction(mark: "@Fair(.strong, .each) ").replacingOccurrences(of: "@In(1...2) by: Int", with: "")
            .replacingOccurrences(of: "n += by", with: "n += 1")
        let reason = rejection(source, model: "OneAction")
        #expect(reason?.contains("this action has none. Write `@Fair(.strong)`.") == true, "\(reason ?? "accepted")")
    }

    @Test("@Fairness of the whole model or of one action is a mark on it", arguments: [
        (".weak(.next)", "Write fairness of the whole model as a mark on the model struct: `@Fair @TLAModel struct OneAction`."),
        (".strong(.next)", "`@Fair(.strong) @TLAModel struct OneAction`."),
        (".weak(.inc)", "Write the fairness of one action as a mark on the action: `@Fair @Action mutating func inc`."),
        (".strong(.inc)", "Write the fairness of one action as a mark on the action: `@Fair(.strong) @Action mutating func inc`."),
        (".weak(.inc, on: n)", "Write the fairness of one action as a mark on the action: `@Fair(on: \\Self.n) @Action mutating func inc`.")
    ])
    func rejectsFairnessOfOneDeclaration(rule: String, message: String) {
        let source = Self.oneAction(extra: "@Fairness var progress: FairnessRule<Action> { \(rule) }")
        let reason = rejection(source, model: "OneAction")
        #expect(reason?.contains(message) == true, "\(reason ?? "accepted")")
    }

    @Test("@Fairness keeps one action's rule that @Fair cannot write: a projection beyond a model property")
    func keepsProjectionBeyondProperty() throws {
        let source = """
        @TLAModel struct OneAction {
            struct Counter: Hashable, Sendable {
                var value: Int
            }
            var counter: Counter = Counter(value: 0)
            @TLAName("Inc") @Action mutating func inc() throws {
                try require(counter.value < 2)
                counter.value += 1
            }
            @Fairness var progress: FairnessRule<Action> { .weak(.inc, on: counter.value) }
        }
        """
        let spec = try CompiledModel(source: source, declarationNamed: "OneAction").parsedSpecification
        try #require(spec.fairness.count == 1)
        guard case .projected(.weakFairness("Inc"), _) = spec.fairness[0] else {
            Issue.record("Expected projected weak fairness of Inc, found \(spec.fairness[0])")
            return
        }
    }
}
