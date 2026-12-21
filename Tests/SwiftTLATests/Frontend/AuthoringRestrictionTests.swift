import SwiftDiagnostics
import SwiftParser
import SwiftSyntax
import Testing
import enum SwiftTLAGateCore.Gate

@Suite("The @TLAModel macro rejects a model the shipped machine could run differently from the checked one")
struct AuthoringRestrictionTests {
    private func diagnostics(_ source: String, nestedInModel: Bool = false) throws -> [Diagnostic] {
        let file = Parser.parse(source: source)
        let model = try #require(file.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first)
        return Gate.authoringDiagnostics(in: model, nestedInModel: nestedInModel)
    }

    private func rules(_ source: String) throws -> [String] {
        try diagnostics(source).map { ($0.diagMessage as? Gate.AuthoringMessage)?.rule.rawValue ?? $0.message }
    }

    /// The source after the first Fix-It of each diagnostic, applied from the end so earlier offsets stay valid.
    private func fixed(_ source: String, nestedInModel: Bool = false) throws -> String {
        let edits = try diagnostics(source, nestedInModel: nestedInModel).compactMap(\.fixIts.first).flatMap(\.edits)
        var bytes = Array(source.utf8)
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            bytes.replaceSubrange(edit.range.lowerBound.utf8Offset..<edit.range.upperBound.utf8Offset, with: edit.replacementBytes)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static let accepted = """
        @TLAModel struct Counter {
            static let limit = 3
            let start: Int
            private(set) var count = 0
            fileprivate(set) var seen: Set<Int> = []
            private var log: [Int] = []
            var doubled: Int { count * 2 }

            init(start: Int) { self.start = start }

            @TLAName("Increment") @Action mutating func increment(@In(0...1) by step: Int) throws {
                try #when(count < Self.limit)
                let pick = try #oneOf([1, 2])
                bump(step)
                for value in seen.sorted() { log.append(value + pick) }
            }

            private mutating func bump(_ step: Int) { count += step }
            func peek() -> Int { count }
        }
        """

    @Test("A model that keeps every rule has no diagnostics")
    func acceptsModelThatKeepsTheRules() throws {
        #expect(try diagnostics(Self.accepted).isEmpty)
    }

    @Test("Only an @Action may be a mutating method that is not private")
    func mutatingMethodAccess() throws {
        let source = """
            @TLAModel struct M {
                private(set) var n = 0
                @TLAName("A") @Action mutating func a() { n += 1 }
                mutating func reset() { n = 0 }
                public mutating func clear() { n = 0 }
            }
            """
        #expect(try rules(source) == ["mutating-method-access", "mutating-method-access"])
        let result = try fixed(source)
        #expect(result.contains("private mutating func reset()"))
        #expect(result.contains("private mutating func clear()"))
        #expect(try rules(result).isEmpty)
    }

    @Test("A stored var is private or has a private setter", arguments: [
        ("var n = 0", "private(set) var n = 0"),
        ("internal(set) var n = 0", "private(set) var n = 0"),
        ("public var n = 0", "private(set) public var n = 0"),
        ("var n: Int { get { 0 } set { } }", "private(set) var n: Int { get { 0 } set { } }")
    ])
    func settableState(written: String, fixedSpelling: String) throws {
        let source = "@TLAModel struct M {\n    \(written)\n    @TLAName(\"A\") @Action mutating func a() {}\n}"
        #expect(try rules(source) == ["settable-state"])
        let result = try fixed(source)
        #expect(result.contains(fixedSpelling))
        #expect(try rules(result).isEmpty)
    }

    @Test("A model nested in a pair gets fileprivate(set), so the pair's machine can still load its state")
    func nestedModelSetter() throws {
        let source = "@TLAModel struct M {\n    var n = 0\n    @TLAName(\"A\") @Action mutating func a() {}\n}"
        #expect(try fixed(source, nestedInModel: true).contains("fileprivate(set) var n = 0"))
    }

    @Test("A static stored var is a hidden input")
    func staticStoredVar() throws {
        let source = """
            @TLAModel struct M {
                static var limit = 3
                static var derived: Int { 3 }
                @TLAName("A") @Action mutating func a() {}
            }
            """
        #expect(try rules(source) == ["static-stored-var"])
        #expect(try fixed(source).contains("static let limit = 3"))
    }

    @Test("Stored state holds no closures and no references", arguments: [
        ("private(set) var onChange: () -> Void = {}", "reference-type-state"),
        ("private(set) var handlers: [Int: @Sendable (Int) -> Int] = [:]", "reference-type-state"),
        ("private(set) var callback = { 1 }", "reference-type-state"),
        ("let owner: AnyObject", "reference-type-state"),
        ("private(set) var node: Node? = nil\n    final class Node {}", "nested-reference-type"),
        ("actor Box {}", "nested-reference-type")
    ])
    func referenceState(written: String, rule: String) throws {
        let source = "@TLAModel struct M {\n    \(written)\n    @TLAName(\"A\") @Action mutating func a() {}\n}"
        #expect(try rules(source).contains(rule))
    }

    @Test("A stored class instance is rejected at the property and at the class")
    func storedNestedClass() throws {
        let source = """
            @TLAModel struct M {
                final class Node {}
                struct Entry { var node: Node }
                private(set) var entry: Entry? = nil
                @TLAName("A") @Action mutating func a() {}
            }
            """
        #expect(try rules(source) == ["nested-reference-type", "reference-type-state"])
    }

    @Test("A struct or enum value in state is accepted")
    func valueState() throws {
        let source = """
            @TLAModel struct M {
                struct Entry { var id: Int }
                enum Phase { case idle, busy(Entry) }
                private(set) var phase = Phase.idle
                @TLAName("A") @Action mutating func a() {}
            }
            """
        #expect(try rules(source).isEmpty)
    }

    private static let process = """
        @TLAModel struct M {
            private(set) var n = 0

            @Process static func run() async throws {
                try await start()
                try await finish()
            }

            mutating func start() async { await outer() }

            mutating func outer() async { await enter() }

            @Step mutating func enter() { n += 1 }

            @Step func finish() {}
        }
        """

    @Test("The process function, its steps and its procedures are private")
    func processAccess() throws {
        #expect(try rules(Self.process) == Array(repeating: "process-access", count: 5))
        #expect(try diagnostics(Self.process).first?.message.contains("process function `run`") == true)
        let result = try fixed(Self.process)
        #expect(result.contains("@Process private static func run()"))
        #expect(result.contains("private mutating func enter()"))
        #expect(result.contains("private func finish()"))
        #expect(try rules(result).isEmpty)
    }

    private static let worker = """
        @TLAModel struct Worker {
            private(set) var inbox: [Int] = []
            private(set) var current: Int?

            @Action mutating func submit(@In(1...2) job: Int) { inbox.append(job) }

            @TLAName("Run") @Process private static func run(@In(1...2) id: Int) async throws {
                while true {
                    try await take(id)
                    try await settle(id)
                }
            }

            private mutating func settle(_ id: Int) async { await finish(id) }

            @Unfair @Step private mutating func take(_ id: Int) throws { try #when(!inbox.isEmpty); current = inbox.removeFirst() }
            @TLAName("Done") @Step private mutating func finish(_ id: Int) { current = nil }
        }
        """

    @Test("A step carries @Step, beside @TLAName and @Unfair, and is awaited only by the process or a procedure")
    func acceptsMarkedSteps() throws {
        #expect(try diagnostics(Self.worker).isEmpty)
        let file = Parser.parse(source: Self.worker)
        let model = try #require(file.statements.first?.item.as(StructDeclSyntax.self))
        let signatures = Gate.check(declaration: model).awaited
        #expect(signatures == ["run": ["take", "settle"], "settle": ["finish"]])
        #expect(Gate.awaitedMethods(in: model) == signatures)
    }

    @Test("A method the process or a procedure awaits is a step, so it carries @Step")
    func unmarkedStep() throws {
        let source = Self.worker
            .replacingOccurrences(of: "@Unfair @Step private mutating func take", with: "@Unfair private mutating func take")
            .replacingOccurrences(of: "@TLAName(\"Done\") @Step private", with: "@TLAName(\"Done\") private")
        let found = try diagnostics(source)
        #expect(found.map { ($0.diagMessage as? Gate.AuthoringMessage)?.rule.rawValue } == ["unmarked-step", "unmarked-step"])
        #expect(found.first?.message == "`take` is awaited by the process, so it is a step. Mark it `@Step`.")
        #expect(found.last?.message == "`finish` is awaited by the process, so it is a step. Mark it `@Step`.")
        let result = try fixed(source)
        #expect(result.contains("@Unfair @Step private mutating func take"))
        #expect(result.contains("@TLAName(\"Done\") @Step private mutating func finish"))
        #expect(try rules(result).isEmpty)
    }

    @Test("Only the process and its procedures call a step, and only with await")
    func stepCalledOutsideTheProcess() throws {
        let source = """
            @TLAModel struct Worker {
                private(set) var inbox: [Int] = []
                private(set) var current: Int?

                @Action mutating func submit(@In(1...2) job: Int) { inbox.append(job); finish() }

                @TLAName("Run") @Process private static func run() async throws {
                    while true {
                        try await take()
                        if try await idle() { try await finish() }
                    }
                }

                @Step private mutating func take() throws { try #when(!inbox.isEmpty); current = inbox.removeFirst(); self.finish() }
                @Step private mutating func finish() { current = nil }
                @Step private func idle() -> Bool { current == nil }
                private mutating func reset() { finish() }
                private func later() async { finish() }

                @Invariant var settled: Bool { idle() || current != nil }
            }
            """
        let found = try diagnostics(source)
        let calls = found.filter { ($0.diagMessage as? Gate.AuthoringMessage)?.rule == .stepCall }
        #expect(calls.count == 5)
        #expect(calls.allSatisfy {
            $0.message == "A step can only be awaited by the process. To share code, make this a plain func."
        })
    }

    @Test("Awaiting a step does not authorize an unawaited step in its argument")
    func stepInArgument() throws {
        let source = """
            @TLAModel struct Worker {
                private(set) var value = 0
                @Process private static func run() async throws {
                    try await consume(read())
                }
                @Step private func read() -> Int { value }
                @Step private mutating func consume(_ n: Int) { value = n }
            }
            """
        let found = try diagnostics(source)
        #expect(found.compactMap { ($0.diagMessage as? Gate.AuthoringMessage)?.rule } == [.stepCall, .unawaitedStep])
        #expect(found.map(\.node.trimmedDescription) == ["read()", "@Step"])
    }

    @Test("@Step marks a synchronous instance method that the model's process awaits", arguments: [
        ("@Step private mutating func spare() async {}", "step-placement", "`spare` is async, so it is a procedure"),
        ("@Step private static func spare() {}", "step-placement", "`spare` is static"),
        ("@Step @Action mutating func spare() {}", "step-placement", "`spare` is both an @Action and a @Step"),
        ("@Step private mutating func spare() {}", "unawaited-step", "No process awaits the step `spare`.")
    ])
    func stepPlacement(member: String, rule: String, message: String) throws {
        let source = Self.worker.replacingOccurrences(of: "    @Action mutating func submit", with: "    \(member)\n    @Action mutating func submit")
        let found = try diagnostics(source)
        let marks = found.compactMap { $0.diagMessage as? Gate.AuthoringMessage }
            .filter { [Gate.AuthoringRule.stepPlacement, .unawaitedStep].contains($0.rule) }
        #expect(marks.map(\.rule.rawValue) == [rule])
        #expect(marks.first?.message.hasPrefix(message) == true)
    }

    @Test("@Step needs a @Process to await it")
    func stepWithoutProcess() throws {
        let source = """
            @TLAModel struct M {
                private(set) var n = 0
                @Action mutating func a() { n += 1 }
                @Step private mutating func b() { n = 0 }
            }
            """
        let found = try diagnostics(source)
        #expect(found.map { ($0.diagMessage as? Gate.AuthoringMessage)?.rule.rawValue } == ["step-placement"])
        #expect(found.first?.message == "`b` is marked @Step, but this model has no @Process to await it. Remove @Step, or add a @Process.")
    }

    @Test("An action does not call an action, and a step does not either")
    func actionCallsAction() throws {
        let rejected = """
            @TLAModel struct M {
                private(set) var n = 0
                @TLAName("A") @Action mutating func a() { n += 1 }
                @TLAName("B") @Action mutating func b() { a(); self.a() }
                @Process private static func run() async throws { try await step() }
                @Step private mutating func step() { a() }
            }
            """
        #expect(try rules(rejected) == Array(repeating: "action-calls-action", count: 3))
        let accepted = """
            @TLAModel struct M {
                private(set) var n = 0
                @TLAName("A") @Action mutating func a() { bump() }
                @TLAName("B") @Action mutating func b() { bump() }
                private mutating func bump() { n += 1 }
            }
            """
        #expect(try rules(accepted).isEmpty)
    }

    @Test("a local value function can share an action’s name without hiding calls to the action")
    func localFunctionAndAction() throws {
        func model(_ extra: String, inside: String = "") -> String {
            """
            @TLAModel struct M {
                private(set) var n = 0
                @Action mutating func advance() {
                    func advance(by x: Int) -> Int {
                        \(inside)
                        return x + 1
                    }
                    n = advance(by: n)
                    \(extra)
                }
            }
            """
        }
        #expect(try rules(model("")).isEmpty)
        #expect(try rules(model("self.advance()")) == ["action-calls-action"])
        #expect(try rules(model("advance()")) == ["action-calls-action"])
        #expect(try rules(model("", inside: "self.advance()")) == ["action-calls-action"])
    }

    @Test("An own action may call a member's action, but not an action of the model itself")
    func ownActionCallsMemberAction() throws {
        let source = """
            @TLAModel struct M {
                private(set) var n = 0
                @Owned private(set) var right = Speaker()
                @TLAName("A") @Action mutating func a() throws { try right.mute(); try self.right.mute() }
                @TLAName("B") @Action mutating func b() throws { try a() }
                @Outputs(of: \\Self.right)
                private mutating func rightSaid(_ output: SpeakerOut) { switch output { case .muted, .beeped: break } }
            }
            """
        let found = try diagnostics(source)
        #expect(found.map { ($0.diagMessage as? Gate.AuthoringMessage)?.rule.rawValue ?? $0.message }
            == ["action-calls-action"])
        #expect(found.first?.message.contains("`b` calls the @Action `a`") == true, "\(found)")
    }

    @Test("An action does not call an action through a helper, at any depth")
    func actionCallsActionThroughHelpers() throws {
        let source = """
            @TLAModel struct M {
                private(set) var n = 0
                @Owned private(set) var right = Speaker()
                @TLAName("A") @Action mutating func a() { n += 1 }
                @TLAName("B") @Action mutating func b() throws { shared(); try right.mute() }
                private mutating func shared() { deeper() }
                private mutating func deeper() { self.a() }
                @Outputs(of: \\Self.right)
                private mutating func rightSaid(_ output: SpeakerOut) { switch output { case .muted, .beeped: break } }
            }
            """
        let found = try diagnostics(source)
        #expect(found.map { ($0.diagMessage as? Gate.AuthoringMessage)?.rule.rawValue ?? $0.message }
            == ["action-calls-action"])
        #expect(found.first?.message == "The helper `deeper`, which the @Action `b` calls, directly or through other helpers, "
            + "calls the @Action `a`, so one step of the shipped machine is two steps of the checked one. "
            + "Move the shared work into a private method that is not an @Action, and call that.")
        let accepted = """
            @TLAModel struct M {
                private(set) var n = 0
                @TLAName("A") @Action mutating func a() { shared() }
                @TLAName("B") @Action mutating func b() { shared() }
                private mutating func shared() { deeper() }
                private mutating func deeper() { n += 1 }
            }
            """
        #expect(try rules(accepted).isEmpty)
    }

    @Test("#anyOf stands only as a stored state property's value or in init", arguments: [
        "var start: Int { #anyOf(0...1) }",
        "static var start = #anyOf(0...1)"
    ])
    func startingValueOutsideStoredState(property: String) throws {
        let source = """
            @TLAModel struct M {
                private(set) var n = #anyOf(0...1)
                private(set) var m: Int
                \(property)
                init() { m = #anyOf(2...3) }
            }
            """
        #expect(try rules(source).filter { $0 != "settable-state" && $0 != "static-stored-var" } == ["starting-value-placement"])
    }

    @Test("Unsafe pointers and unchecked references are rejected", arguments: [
        "private(set) var raw: UnsafeMutablePointer<Int>? = nil",
        "private(set) var handle: Unmanaged<AnyObject>? = nil",
        "private func f() { var x = 0; withUnsafeMutablePointer(to: &x) { _ in } }",
        "nonisolated(unsafe) private static let shared = 0",
        "private func g() { let f = { [unowned box = Box()] in _ = box } }"
    ])
    func unsafeConstruct(written: String) throws {
        let source = "@TLAModel struct M {\n    \(written)\n    @TLAName(\"A\") @Action mutating func a() {}\n}"
        #expect(try rules(source).contains("unsafe-construct"))
    }

    @Test("A hidden input is rejected", arguments: [
        "let now = Date()",
        "let now = Date(from: 1)",
        "let id = UUID()",
        "let id = MemberID<Light>()",
        "let id = SwiftTLA.MemberID<Light>()",
        "let roll = Int.random(in: 0...3)",
        "let pick = [1, 2].randomElement()",
        "let pick = randomElement(from: Set([1, 2]))",
        "let pick = SwiftTLA.randomElement(from: Set([1, 2]))",
        "let roll = Int.random(from: [1, 2])",
        "_ = printValue(n)",
        "_ = SwiftTLA.printValue(n, returning: true)",
        "let order = [1, 2].shuffled()",
        "let home = ProcessInfo.processInfo.environment",
        "print(n)",
        "Task { }",
        "let at = time(nil)"
    ])
    func hiddenInput(statement: String) throws {
        let source = """
            @TLAModel struct M {
                private(set) var n = 0
                @TLAName("A") @Action mutating func a() { \(statement) }
            }
            """
        #expect(try rules(source) == ["hidden-input"])
    }

    @Test("The author's own names and SwiftTLA's choice words are not hidden inputs")
    func ownNamesAreNotHiddenInputs() throws {
        let source = """
            @TLAModel struct M {
                enum Task { case idle, random }
                private(set) var time = 0
                private(set) var task = Task.idle
                @TLAName("A") @Action mutating func a() {
                    time += 1
                    task = .random
                    let next = Task.idle
                    _ = next
                    _ = #choose(from: Set([1, 2])) { $0 == 1 }
                }
            }
            """
        #expect(try rules(source).isEmpty)
    }

    @Test("A loop over a stored Set or Dictionary walks a sorted copy", arguments: [
        ("for x in seen { n += x }", true),
        ("for x in self.seen { n += x }", true),
        ("for key in table.keys { n += key }", true),
        ("for x in seen.sorted() { n += x }", false),
        ("for key in table.keys.sorted() { n += key }", false),
        ("for x in list { n += x }", false)
    ])
    func unorderedIteration(loop: String, rejected: Bool) throws {
        let source = """
            @TLAModel struct M {
                private(set) var n = 0
                let seen: Set<Int>
                let table: [Int: Int]
                let list: [Int]
                @TLAName("A") @Action mutating func a() { \(loop) }
            }
            """
        #expect(try rules(source) == (rejected ? ["unordered-iteration"] : []))
    }

    @Test("A model nested in another model is left to its own expansion")
    func nestedModelsAreSkipped() throws {
        let source = """
            @TLAModel struct Pair {
                @TLAModel struct Inner {
                    var n = 0
                    mutating func reset() { n = Int.random(in: 0...1) }
                    @TLAName("A") @Action mutating func a() {}
                }
                @TLAName("A") @Action mutating func a() {}
            }
            """
        #expect(try rules(source).isEmpty)
    }
}
