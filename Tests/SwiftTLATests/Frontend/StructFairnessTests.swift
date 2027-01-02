import Testing
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftTLAExport
import struct SwiftTLACheckedModel.Model
import enum SwiftTLAGateCore.Gate
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

@Suite("Typed action families in struct fairness declarations")
struct StructFairnessTests {
    private let fixture = "StructFairnessFixtures.swift"

    @Test("The SwiftTLAMacros qualifier preserves weak fairness of Next")
    func qualifiedFairness() throws {
        let plain = try StructNextFairCountdown(configuredWith: .init(start: 0))
        let qualified = try QualifiedNextFairCountdown(configuredWith: .init(start: 0))
        let expected = try plain.fairnessConditions()
        let actual = try qualified.fairnessConditions()
        #expect(expected.count == 1)
        #expect(actual.map(\.name) == expected.map(\.name))
        #expect(actual.map(\.isStrong) == [false])
        #expect(actual.first?.matches(.tick) == true)

        let plainRun = CheckRequest<StructNextFairCountdown>("Countdown",
            configuration: .init(start: 3), checking: [.Done], deadlock: nil)
        let qualifiedRun = CheckRequest<QualifiedNextFairCountdown>("Countdown",
            configuration: .init(start: 3), checking: [.Done], deadlock: nil)
        let plainGraph = try plainRun.explore(maximumStates: 10)
        let qualifiedGraph = try qualifiedRun.explore(maximumStates: 10)
        #expect(plainGraph.temporalResults[.Done]?.status == .satisfied)
        #expect(qualifiedGraph.temporalResults[.Done]?.status == .satisfied)
        func obligations(_ name: String) throws -> [Substring] {
            let source = try fixtureDeclaration(of: name, in: "StructModelFixtures.swift")
            let checked = try checkedModel(source: source.description, declaration: name, values: ["start": "3"])
            return try checked.exported().tla.split(separator: "\n").filter { $0.contains("WF_") }
        }
        let plainWF = try obligations("StructNextFairCountdown")
        let qualifiedWF = try obligations("QualifiedNextFairCountdown")
        #expect(!plainWF.isEmpty)
        #expect(qualifiedWF == plainWF)
    }

    @Test("A foreign qualifier cannot silently drop a fairness declaration")
    func rejectForeignFairness() {
        let source = """
        @TLAModel struct Foreign {
            private(set) var n = 0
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
        let source = try fixtureDeclaration(of: "FairGroup", in: fixture)
        let model = try checkedModel(source: source.description, declaration: "FairGroup", values: ["seats": "Set([1, 2])"])
        let each = try #require(model.fairnessGroups.first { $0.name.swift == "progress" })
        let combinedGroup = try #require(model.fairnessGroups.first { $0.name.swift == "combined" })
        guard case .each(let seat) = each.target else {
            Issue.record("The seat should be bound by the outer universal quantifier")
            return
        }
        #expect(seat.name.swift == "seat")
        #expect(each.strong)
        #expect(!combinedGroup.strong && combinedGroup.target == .families)
        #expect(each.actions == combinedGroup.actions)
        #expect(each.actions.map { model.actions[$0].name.tla } == ["Take", "Drop"])
        let configuration = FairGroup.Configuration(seats: [1, 2])
        let machine = try FairGroup(configuredWith: configuration)
        let conditions = try machine.fairnessConditions()
        #expect(conditions.count == 3)
        let first = try #require(conditions.first { $0.isStrong && $0.matches(.drop(seat: 1)) })
        #expect(first.matches(.take(seat: 1, active: true)))
        #expect(first.matches(.take(seat: 1, active: false)))
        #expect(!first.matches(.take(seat: 2, active: true)))
        let combined = try #require(conditions.first { !$0.isStrong })
        #expect(combined.matches(.take(seat: 1, active: true)))
        #expect(combined.matches(.drop(seat: 2)))
        let tla = try model.exported().tla
        #expect(tla.contains("SF_"))
        #expect(tla.contains("WF_"))
    }

    @Test("A process family can explicitly group its steps without losing its default fairness")
    func processStepGroup() throws {
        let machine = try FairStep(configuredWith: .init())
        let conditions = try machine.fairnessConditions()
        #expect(conditions.count == 4)
        for id in 1...2 {
            for strong in [false, true] {
                let matching = conditions.filter { $0.isStrong == strong && $0.matches(.begin(process: id)) }
                try #require(matching.count == 1)
                let obligation = matching[0]
                #expect(obligation.matches(.end(process: id)))
                let other = 3 - id
                #expect(!obligation.matches(.begin(process: other)))
                #expect(!obligation.matches(.end(process: other)))
            }
        }

        let source = try fixtureDeclaration(of: "FairStep", in: fixture)
        let model = try checkedModel(source: source.description, declaration: "FairStep")
        let group = try #require(model.fairnessGroups.first { $0.name.swift == "progress" })
        #expect(group.strong)
        guard case .each = group.target else {
            Issue.record("Expected one explicit obligation per process member")
            return
        }
        #expect(group.actions.map { model.actions[$0].name.swift } == ["begin", "end"])
        #expect(group.actions.allSatisfy { model.actions[$0].fairness == .weakEach })
        let tla = try model.exported().tla
        let header = try #require(tla.split(separator: "\n").first { $0.hasPrefix("progress(") })
        let binder = try #require(header.firstMatch(of: #/\((\w+)\) ==/#)).1
        #expect(tla.contains("\(header)\n    \\/ begin(\(binder))\n    \\/ end(\(binder))\n"))
        #expect(tla.contains("SF_vars(progress(\(binder)))"))
        let weak = try #require(tla.split(separator: "\n").first { $0.contains("WF_vars(") })
        #expect(weak.contains("begin(") && weak.contains("end("))
    }

    @Test(arguments: [
        (".begin(process: id)", ".begin(id: id)", "first argument"),
        ("@Fairness func progress(@In(1...2)", "@Fairness func progress(@In(1...3)", "same population")
    ])
    func rejectsWrongProcessStepGroup(original: String, replacement: String, message: String) throws {
        let source = try fixtureDeclaration(of: "FairStep", in: fixture).description
        let invalid = source.replacingOccurrences(of: original, with: replacement)
        try #require(invalid != source)
        let result = Gate.check(source: invalid, file: fixture)
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains(message) }, "\(result.diagnostics)")
        let reason = rejection(invalid, model: "FairStep")
        #expect(reason?.contains(message) == true, "\(reason ?? "accepted")")
    }

    @Test("Per-participant fairness needs a fixed payload domain, even on a holder",
          arguments: [#"\Self.numbers"#, "1...2"])
    func groupedHolderPayload(_ domain: String) throws {
        let child = """
            @TLAModel struct Counter {
                private(set) var value = 0
                @Action mutating func advance() throws { try #when(value == 0); value = 1 }
            }

            """
        let owner = """
            @TLAModel struct Owner {
                @Owned private(set) var counter = Counter()
                var numbers: ClosedRange<Int> { 1...(2 - counter.value) }
                @Action mutating func select(id: Bool, @In(\(domain)) number: Int) throws {
                    try counter.advance()
                }
                @Fairness func progress(id: Bool) -> FairnessRule<Action> {
                    .weak(anyOf: [.select(id: id)])
                }
            }
            """
        let result = Gate.check(source: child + owner, file: "Group.swift")
        // The attached macro sees Owner alone, while the target gate has both declarations.
        let declaration = try #require(Parser.parse(source: owner).statements.first?.item.as(StructDeclSyntax.self))
        let attribute = try #require(declaration.attributes.first?.as(AttributeSyntax.self))
        let context = BasicMacroExpansionContext()
        _ = try MacroExpansionHost.ModelMacro.expansion(of: attribute, providingMembersOf: declaration,
            conformingTo: [], in: context)
        if domain == "1...2" {
            #expect(context.diagnostics.isEmpty, "\(context.diagnostics)")
            let model = try #require(result.models.first { $0.name.swift == "Owner" }, "\(result.diagnostics)")
            let tla = try model.exported().tla
            #expect(tla.contains(#"progress(participant) == \E number \in 1..2 : select(participant, number)"#))
            #expect(tla.contains(#"\A participant \in BOOLEAN : WF_counter(progress(participant))"#))
        } else {
            let argument = "@In(\(domain)) number: Int"
            let reason = "A fairness promise is made for a fixed set of values of `number`."
            #expect(!result.models.contains { $0.name.swift == "Owner" })
            let error = try #require(result.diagnostics.first { $0.message.contains(reason) }, "\(result.diagnostics)")
            #expect(String(decoding: Array((child + owner).utf8)[error.span.utf8], as: UTF8.self) == argument)
            // The macro alone can't see `Counter`, so it leaves the verdict to the target's gate.
            #expect(context.diagnostics.isEmpty, "\(context.diagnostics)")
        }
    }

    @Test("Selecting an exclusion changes the per-seat group and keeps the global obligation")
    func selectedProfile() throws {
        let config = FairGroup.Configuration(seats: [1, 2])
        let machine = try FairGroup(configuredWith: config)
        let run = CheckRequest<FairGroup>("Reduced", configuration: config,
            checking: [], fairness: "onlyTake")
        let selected = try run.fairnessConditions(on: machine)
        #expect(selected.count == 3)
        #expect(selected.filter { $0.isStrong }.allSatisfy { !$0.matches(.drop(seat: 1)) })
        #expect(selected.contains { !$0.isStrong && $0.matches(.drop(seat: 1)) })
        #expect(try machine.fairnessConditions().contains { $0.isStrong && $0.matches(.drop(seat: 1)) })
    }

    @Test("A return progresses one client, a crash changes the projection without preserving the guard")
    func projectedProgress() throws {
        let machine = try FairProjection(configuredWith: .init())
        let conditions = try machine.fairnessConditions()
        #expect(conditions.count == 3)
        let returns = conditions.filter { !$0.matches(.crash) }
        #expect(returns.count == 2)
        var returned = machine
        try returned.step(.giveBack(client: .left))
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
        try crashed.step(.crash)
        #expect(try !progresses(machine.snapshot, crashed.snapshot))
    }

    @Test("A rule for each participant reads the parameter it names, not the action's first")
    func participantIsTheRulesParameter() throws {
        let machine = try FairHandOff(configuredWith: .init())
        let conditions = try machine.fairnessConditions()
        // One promise for each client, as the export's `\A participant \in Client`.
        #expect(conditions.count == 2)
        var handed = machine
        try handed.step(.hand(urgent: false, to: .left))
        var changed = 0
        for condition in conditions {
            #expect(condition.matches(.hand(urgent: false, to: .right)))
            let changes = try #require(condition.changes)
            if try changes(machine.snapshot, handed.snapshot) { changed += 1 }
        }
        #expect(changed == 1)
    }

    @Test("A rule's `@In` participant makes a promise for each of its values and no other")
    func participantDomain() throws {
        let machine = try FairTwoClients(configuredWith: .init())
        let conditions = try machine.fairnessConditions()
        #expect(conditions.count == 2)
        var middle = machine
        try middle.step(.hand(to: .middle))
        var left = machine
        try left.step(.hand(to: .left))
        var changedByMiddle = 0, changedByLeft = 0
        for condition in conditions {
            let changes = try #require(condition.changes)
            if try changes(machine.snapshot, middle.snapshot) { changedByMiddle += 1 }
            if try changes(machine.snapshot, left.snapshot) { changedByLeft += 1 }
        }
        #expect(changedByMiddle == 0)
        #expect(changedByLeft == 1)
        let source = try fixtureDeclaration(of: "FairTwoClients", in: "StructFairnessFixtures.swift")
        let tla = try checkedModel(source: source.description, declaration: "FairTwoClients").exported().tla
        #expect(tla.contains(#"\A participant \in {left, right} : WF_"#), "\(tla)")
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
            private(set) var value = 0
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
            private(set) var value = 0
            var members: ClosedRange<Int> { 1...2 }

            \(mark)@TLAName("Visits") @Process
            private static func visit(@In(\\Self.members) member: Int) async throws {
                while true {
                    try await rest(member)
                    try await work(member)
                }
            }

            \(restMark)@Step private func rest(_ member: Int) {}
            @Step private mutating func work(_ member: Int) { value = member }
            \(extra)
        }
        """
    }

    @Test("Process fairness covers each member and only the eligible turns", arguments: [
        ("", false, false), ("@Fair(.strong) ", true, false), ("", false, true), ("@Fair(.strong) ", true, true)
    ])
    func processFairness(mark: String, strong: Bool, excludeRest: Bool) throws {
        let source = Self.family(mark: mark, restMark: excludeRest ? "@Unfair " : "")
        let model = try checkedModel(source: source, declaration: "FairFamily")
        let plan = try #require(model.processes.first?.plan)
        let names = excludeRest ? ["work"] : ["rest", "work"]
        let expected: Model.Fairness = strong ? .strongEach : .weakEach
        #expect(plan.turns.filter { $0.fairness == expected }.map(\.action) == names)
        #expect(model.actions.map(\.fairness) == [excludeRest ? .none : expected, expected])
    }

    @Test("A process accepts only a strong fairness mark", arguments: [
        ("@Fair ", "", "A process is fair already."),
        ("@Fair(.each) ", "", "A process is fair to each member."),
        ("@Fair(on: \\Self.value) ", "", "A process is fair to each member."),
        ("@Fair @Fair ", "", "Write @Fair once on a declaration."),
        ("", "@Process(fairness: .weak)", "Use `@Process` without a fairness argument."),
        ("", "@Process(fairness: .strong)", "Use `@Fair(.strong) @Process` without a fairness argument.")
    ])
    func rejectsProcessFairness(mark: String, attribute: String, message: String) {
        var source = Self.family(mark: mark)
        if !attribute.isEmpty { source = source.replacingOccurrences(of: "@TLAName(\"Visits\") @Process", with: attribute) }
        let reason = rejection(source, model: "FairFamily")
        #expect(reason?.contains(message) == true, "\(reason ?? "accepted")")
    }

    @Test("@Unfair marks only a step, and a step takes no @Fair", arguments: [
        ("@Fair ", "", "Only @Unfair is accepted on a step."),
        ("", "@Unfair @TLAName(\"Reset\") @Action mutating func reset() { value = 0 }", "Put @Unfair on a @Step method"),
        ("", "@Fair var twice: Int { value * 2 }", "Put @Fair on an @Action method, the @Process function, a @Service property or the @TLAModel struct.")
    ])
    func rejectsMarkPlacement(restMark: String, extra: String, message: String) {
        let source = Self.family(mark: "", extra: extra, restMark: restMark)
        let result = Gate.check(source: source, file: "FairFamily.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.first?.message.contains(message) == true)
        let reason = rejection(source, model: "FairFamily")
        #expect(reason?.contains(message) == true, "\(reason ?? "accepted")")
    }

    private static func single(_ attribute: String, stepMark: String = "") -> String {
        """
        @TLAModel struct FairSingle {
            private(set) var value = 0
            \(attribute) private static func count() async throws {
                while true { try await step() }
            }
            \(stepMark)@Step private mutating func step() { value = 1 - value }
            @Action mutating func reset() { value = 0 }
        }
        """
    }

    @Test("A single process makes its own promise, independent of actions")
    func singleProcessFairness() throws {
        for (mark, expected) in [("@Process", Model.Fairness.weak), ("@Fair(.strong) @Process", .strong)] {
            let model = try checkedModel(source: Self.single(mark), declaration: "FairSingle")
            let fair = model.actions.filter { $0.fairness != .none }
            #expect(fair.map(\.name.swift) == ["step"])
            #expect(fair.map(\.fairness) == [expected])
        }
        let source = Self.single("@Process", stepMark: "@Unfair ")
        let exempt = try checkedModel(source: source, declaration: "FairSingle")
        #expect(exempt.actions.allSatisfy { $0.fairness == .none })
        #expect(try !exempt.exported().tla.contains("WF_"))
    }

    @Test("Only eligible turns of procedures join the process's promise")
    func procedureFairness() throws {
        let source = """
        @TLAModel struct FairProcedure {
            private(set) var value = 0

            @Process private static func run() async throws {
                try await start()
                try await handle()
            }

            @Step private func start() {}
            private mutating func handle() async {
                await pause()
                await apply()
            }
            @Unfair @Step private func pause() {}
            @TLAName("Commit") @Step private mutating func apply() { value = 1 }
        }
        """
        let model = try checkedModel(source: source, declaration: "FairProcedure")
        let plan = try #require(model.processes.first?.plan)
        #expect(plan.turns.filter { $0.fairness == .weak }.map(\.action) == ["start", "procedure.handle.Commit"])
        #expect(model.actions.map(\.fairness) == [.weak, .none, .weak])
    }

    @Test("A procedure shares its caller's family even when the member list is unsorted")
    func familyProcedureFairness() throws {
        let source = """
        @TLAModel struct FairFamilyProcedure {
            private(set) var value = 0

            @Fair(.strong) @Process private static func run(@In(Set<Int>([2, 1])) id: Int) async throws {
                try await start(id)
                try await handle(id)
            }

            @Step private func start(_ id: Int) {}
            private mutating func handle(_ id: Int) async { await apply(id) }
            @Step private mutating func apply(_ id: Int) { value = id }
        }
        """
        let model = try checkedModel(source: source, declaration: "FairFamilyProcedure")
        let plan = try #require(model.processes.first?.plan)
        #expect(plan.turns.filter { $0.fairness == .strongEach }.map(\.action) == ["start", "procedure.handle.apply"])
        let obligations = try model.exported().tla.split(separator: "\n").filter { $0.contains("SF_") }
        try #require(obligations.count == 1)
        #expect(obligations[0].contains(#"\A id \in"#))
        #expect(obligations[0].contains(#"SF_vars(start(id) \/ apply(id))"#))
    }

    @Test("A single process also rejects redundant marks and the old spelling", arguments: [
        ("@Fair @Process", "A process is fair already."),
        ("@Process(fairness: .weak)", "Use `@Process` without a fairness argument.")
    ])
    func rejectsSingleProcessFairness(attribute: String, message: String) {
        let reason = rejection(Self.single(attribute), model: "FairSingle")
        #expect(reason?.contains(message) == true, "\(reason ?? "accepted")")
    }

    @Test("A separate promise on the whole model still covers the next step", arguments: [
        ("@Fair ", Model.Fairness.weak),
        ("@Fair(.strong) ", Model.Fairness.strong)
    ])
    func modelFairness(mark: String, condition: Model.Fairness) throws {
        let source = mark + Self.family(mark: "")
        let model = try checkedModel(source: source, declaration: "FairFamily")
        #expect(model.actions.map(\.name.swift) == ["rest", "work"])
        #expect(model.actions.map(\.fairness) == [.weakEach, .weakEach])
        #expect(model.nextFairness == condition)
        let next = condition == .weak ? "WF_vars(Next)" : "SF_vars(Next)"
        #expect(try model.exported().tla.contains(next))
    }

    @Test("On the model struct @Fair takes nothing or .strong", arguments: ["@Fair(.each) ", "@Fair(on: \\Self.value) "])
    func rejectsModelFairnessArguments(mark: String) {
        let reason = rejection(mark + Self.family(mark: ""), model: "FairFamily")
        #expect(reason?.contains("On the model struct, @Fair takes nothing or `.strong`") == true, "\(reason ?? "accepted")")
    }

    @Test("A process takes its promise from @Process", arguments: [
        (".weakForEachProcess(excluding: [])", "`@Process`"),
        (".strongForEachProcess(excluding: [.rest])", "`@Fair(.strong) @Process`")
    ])
    func rejectsProcessFairnessRule(rule: String, replacement: String) {
        let source = Self.family(mark: "", extra: "@Fairness var progress: FairnessRule<Action> { \(rule) }")
        let reason = rejection(source, model: "FairFamily")
        #expect(reason?.contains("Use \(replacement) for process fairness.") == true,
            "\(reason ?? "accepted")")
    }

    private static func oneAction(mark: String = "", attribute: String = "@TLAName(\"Inc\") @Action", extra: String = "") -> String {
        """
        @TLAModel struct OneAction {
            private(set) var n = 0
            \(mark)\(attribute) mutating func inc(@In(1...2) by: Int) throws {
                try #when(n < 2)
                n += by
            }
            \(extra)
        }
        """
    }

    @Test("@Fair keeps the strength and scope of the marked action", arguments: [
        ("@Fair ", Model.Fairness.weak),
        ("@Fair(.strong) ", Model.Fairness.strong),
        ("@Fair(.each) ", Model.Fairness.weakEach),
        ("@Fair(.strong, .each) ", Model.Fairness.strongEach),
        ("@SwiftTLAMacros.Fair ", Model.Fairness.weak)
    ])
    func actionFairness(mark: String, condition: Model.Fairness) throws {
        let model = try checkedModel(source: Self.oneAction(mark: mark), declaration: "OneAction")
        #expect(model.actions.map(\.name.tla) == ["Inc"])
        #expect(model.actions.map(\.fairness) == [condition])
        #expect(model.actions.first?.fairnessProjection == nil)
    }

    @Test("@Fair(on:) counts only steps that change a model property", arguments: [
        ("@Fair(on: \\Self.n) ", false), ("@Fair(.strong, on: \\Self.n) ", true)
    ])
    func projectedActionFairness(mark: String, strong: Bool) throws {
        let model = try checkedModel(source: Self.oneAction(mark: mark), declaration: "OneAction")
        #expect(model.actions.map(\.name.tla) == ["Inc"])
        #expect(model.actions.map(\.fairness) == [strong ? .strong : .weak])
        let projection = try #require(model.actions.first?.fairnessProjection)
        guard case .field(let field) = projection.kind else {
            Issue.record("Expected an action projected on one field")
            return
        }
        #expect(model.fields[field.index].name.swift == "n")
    }

    @Test("An action's old fairness arguments and a misused @Fair are rejected with the mark to write", arguments: [
        ("", "@TLAName(\"Inc\") @Action(fairness: .weak)", "`@Fair @Action`"),
        ("", "@TLAName(\"Inc\") @Action(fairness: .strongForEach)", "`@Fair(.strong, .each) @Action`"),
        ("", "@TLAName(\"Inc\") @Action(fairness: .weak, on: \\Self.n)", "`@Fair(on: \\Self.n) @Action`"),
        ("@Fair(.each, .each) ", "@TLAName(\"Inc\") @Action", "@Fair takes nothing, `.strong`, `.each` or `.strong, .each`"),
        ("@Fair(.weak) ", "@TLAName(\"Inc\") @Action", "@Fair takes nothing, `.strong`, `.each` or `.strong, .each`"),
        ("", "@Action(\"Inc\")", "Name the action by its method. Write `@TLAName(\"Inc\")` to give it another name in TLA+."),
        ("", "@TLAName(\"in.c\") @Action", "`in.c` is not a TLA+ identifier."),
        ("", "@TLAName(\"Append\") @Action", "`Append` is a TLA+ standard module's name.")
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
            private(set) var counter: Counter = Counter(value: 0)
            @TLAName("Inc") @Action mutating func inc() throws {
                try #when(counter.value < 2)
                counter.value += 1
            }
            @Fairness var progress: FairnessRule<Action> { .weak(.inc, on: counter.value) }
        }
        """
        let model = try checkedModel(source: source, declaration: "OneAction")
        try #require(model.fairnessGroups.count == 1)
        let group = model.fairnessGroups[0]
        #expect(!group.strong)
        #expect(group.actions.map { model.actions[$0].name.tla } == ["Inc"])
        guard case .projected(nil, let projection?, nil) = group.target else {
            Issue.record("Expected a projection beyond a single property")
            return
        }
        guard case .recordField = projection.kind else {
            Issue.record("Expected a field of the nested counter")
            return
        }
    }
}
