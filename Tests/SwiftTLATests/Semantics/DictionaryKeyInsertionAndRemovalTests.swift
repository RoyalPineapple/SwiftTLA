import Testing
import SwiftSyntax
import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLACompiler

private let fixtures = "DictionaryKeyInsertionAndRemovalFixtures.swift"

/// `DictionaryKeySteps` written with Swift's own dictionary.
private struct PlainKeySteps: Equatable {
    var table: [Int: Int]
    var flags: [Bool: Int]
    var cursor: Int
    var stride: Int

    init(_ state: DictionaryKeySteps.State) {
        table = Dictionary(uniqueKeysWithValues: state.table.map { ($0.key, $0.value) })
        flags = Dictionary(uniqueKeysWithValues: state.flags.map { ($0.key, $0.value) })
        cursor = state.cursor
        stride = state.stride
    }

    func applying(_ action: DictionaryKeySteps.Action) -> ExpectedStep<Self> {
        var next = self
        switch action {
        case .put:
            guard cursor < 5 else { return .disabled }
            next.table[cursor] = cursor + 10
            next.cursor = cursor + 1
        case .overwrite:
            next.table[cursor] = cursor + 20
        case .drop:
            next.table[cursor] = nil
        case .dropPresent:
            guard table[cursor] != nil else { return .disabled }
            next.table[cursor] = nil
        case .putSum:
            switch checkedSum(cursor, stride) {
            case .success(let total): next.table[cursor] = total
            case .failure(let reason): return .failure(reason)
            }
        case .dropSum:
            switch checkedSum(cursor, stride) {
            case .success(let key): next.table[key] = nil
            case .failure(let reason): return .failure(reason)
            }
        case .flag:
            next.flags[cursor > 1] = cursor
        case .unflag:
            next.flags[cursor > 1] = nil
        case .move:
            guard let value = table[cursor] else { return .disabled }
            next.flags[cursor > 1] = value
            next.table[cursor] = nil
        case .shift:
            guard let value = table[cursor] else { return .disabled }
            next.table[cursor] = nil
            next.table[cursor + 1] = value
        case .pair:
            next.table[cursor] = 0
            next.table[cursor + 1] = 1
        case .putBoth:
            switch (checkedSum(cursor, stride), checkedSum(stride, cursor)) {
            case (.failure(let reason), _), (.success, .failure(let reason)): return .failure(reason)
            case (.success(let key), .success(let value)): next.table[key] = value
            }
        case .rewind:
            guard cursor > 0 else { return .disabled }
            next.cursor = cursor - 1
        }
        return .next(next)
    }
}

/// Every dictionary `GrowingDictionary` can hold: each key is absent, or maps to 0 or 1.
private var everyGrownDictionary: Set<[Int: Int]> {
    var all: Set<[Int: Int]> = [[:]]
    for key in 0...2 {
        for entries in all {
            for value in 0...1 {
                var grown = entries
                grown[key] = value
                all.insert(grown)
            }
        }
    }
    return all
}

struct DictionaryKeyInsertionAndRemovalTests {
    @Test("inserting or removing one key steps like plain Swift on present and absent keys; send agrees with successors")
    func keySteps() throws {
        typealias Machine = DictionaryKeySteps.Machine
        let witness = StepWitness<Machine, PlainKeySteps>(
            actions: DictionaryKeySteps.Action.allCases, plain: PlainKeySteps.init,
            expected: { $0.applying($1) }, successors: { try $0.successors(for: $1) }, send: { try $0.send($1) })
        try witness.check(from: Machine.initialMachines(), steps: 400)
    }

    @Test("a step that inserts or removes one key of a state dictionary changes the dictionary in place")
    func keyStepsCommitInPlace() throws {
        let commits = try inPlaceCommits(DictionaryKeySteps.self, in: fixtures)
        // `shift` and `pair` change two keys in one expression; they build the new dictionary as a value.
        #expect(Set(commits.keys) == [
            "put", "overwrite", "drop", "dropPresent", "putSum", "dropSum", "flag", "unflag", "move", "putBoth"
        ])
        for name in ["put", "overwrite", "putSum", "flag", "putBoth"] {
            let commit = try #require(commits[name])
            #expect(commit.contains("SwiftTLA._nativeDictionaryInsertInPlace(&") && !commit.contains("uniqueKeysWithValues"), "\(name)")
        }
        for name in ["drop", "dropPresent", "dropSum", "unflag"] {
            let commit = try #require(commits[name])
            #expect(commit.contains("SwiftTLA._nativeDictionaryRemoveInPlace(&") && !commit.contains("uniqueKeysWithValues"), "\(name)")
        }
        let move = try #require(commits["move"])
        #expect(move.contains("SwiftTLA._nativeDictionaryInsertInPlace(&") && move.contains("SwiftTLA._nativeDictionaryRemoveInPlace(&"))
        // The presence guard asks the dictionary; it does not build the set of keys.
        #expect(move.contains(try Regex(#"SwiftTLA\._nativeFunctionContains\(_value_table_\d+, _value_cursor_\d+\)"#)))
    }

    @Test("a dictionary grows and shrinks one key at a time and its key count follows the counter")
    func growsAndShrinks() throws {
        let report = try GrowingDictionary.Machine.makeMachine().checkReport(
            properties: [.CountsKeys, .ValuesAreBits], checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        let reached = graph.transitions.keys.map { snapshot in
            Dictionary(uniqueKeysWithValues: snapshot.state.entries.map { ($0.key, $0.value) })
        }
        #expect(reached.count == 27)
        #expect(Set(reached) == everyGrownDictionary)
        #expect(graph.transitions.keys.allSatisfy { $0.state.count == $0.state.entries.count })
    }

    @Test("a sequential algorithm that counts into a growing dictionary runs to completion like plain Swift",
          arguments: [[Int](), [1], [0, 1, 0, 2, 2, 0], [2, 2, 2], [0, 1, 2]])
    func talliesInput(input: [Int]) throws {
        typealias Machine = SequentialTally.Machine
        let start = try Machine.makeMachine(configuration: .init(input: input))

        var stepped = start
        // One `count` for each element and one more to leave the loop; one `prune` for each key and one more.
        for _ in 0...input.count { try stepped.send(.count) }
        for _ in 0...3 { try stepped.send(.prune) }
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try stepped.send(.prune) }

        var run = start
        _ = try run.runToCompletion(maximumSteps: 100)
        #expect(run.snapshot == stepped.snapshot)

        var counts: [Int: Int] = [:]
        for value in input { counts[value, default: 0] += 1 }
        let expected = counts.filter { $0.value > 1 }
        #expect(Dictionary(uniqueKeysWithValues: run.state.tally.map { ($0.key, $0.value) }) == expected)
        #expect(run.state.pending.isEmpty)
    }

    @Test("an insertion exports as a function over the domain with the key; a removal over the domain without it")
    func exportedFunctions() throws {
        let bundle = try compiledFixture(GrowingDictionary.self, in: fixtures).render()
            .tlaBundle(checking: ["CountsKeys", "ValuesAreBits"], checkDeadlock: false)
        let module = bundle.root.tla
        let insertion = #"""
        [__typedPartialFunctionOverrideEntry \in (DOMAIN entries \cup {key}) |-> (IF (__typedPartialFunctionOverrideEntry = key) THEN value ELSE entries[__typedPartialFunctionOverrideEntry])]
        """#
        let removal = #"""
        [__typedFunctionRemovalEntry \in (DOMAIN entries \ {key}) |-> entries[__typedFunctionRemovalEntry]]
        """#
        let replace = try #require(module.split(separator: "\n").first { $0.hasPrefix("replace(key, value) ==") })
        #expect(replace.contains(insertion))
        let dropAbsent = try #require(module.split(separator: "\n").first { $0.hasPrefix("dropAbsent(key) ==") })
        #expect(dropAbsent.contains(removal))
        #expect(module.contains("CountsKeys == (Cardinality(DOMAIN entries) = count)"))
    }

    @Test("a removal and an insertion in one expression export with different bound names")
    func chainedChangesBindDistinctNames() throws {
        let bundle = try compiledFixture(DictionaryKeySteps.self, in: fixtures).render()
            .tlaBundle(checking: [], checkDeadlock: false)
        let lines = bundle.root.tla.split(separator: "\n")
        // TLA+ rejects a bound name that is declared again inside its own scope.
        let shift = try #require(lines.first { $0.hasPrefix("shift ==") })
        #expect(shift.contains(#"""
        [__typedPartialFunctionOverrideEntry \in (DOMAIN [__typedFunctionRemovalEntry \in (DOMAIN table \ {cursor}) |-> table[__typedFunctionRemovalEntry]] \cup {(cursor + 1)}) |->
        """#))
        let pair = try #require(lines.first { $0.hasPrefix("pair ==") })
        #expect(pair.contains(#"""
        ELSE [__typedPartialFunctionOverrideEntry_1 \in (DOMAIN table \cup {cursor}) |-> (IF (__typedPartialFunctionOverrideEntry_1 = cursor) THEN 0 ELSE table[__typedPartialFunctionOverrideEntry_1])][__typedPartialFunctionOverrideEntry])]
        """#))
    }

    @Test("the syntax front end reads the key spellings as the typed handles build them")
    func parserAgreesWithTypedHandles() throws {
        #expect(try syntaxSource(GrowingDictionary.self, in: fixtures).actions == GrowingDictionary.spec.actions)
        #expect(try syntaxSource(DictionaryKeySteps.self, in: fixtures).actions == DictionaryKeySteps.spec.actions)
        #expect(try syntaxSource(SequentialTally.self, in: fixtures).actions == SequentialTally.spec.actions)

        let parser = ParserSession(sourceTypes: .init(enums: [
            .init(typeName: "Key", cases: [("first", .string("key-first"))], isFiniteDomain: true),
            .init(typeName: "Entry", cases: [("first", .string("entry-first"))], isFiniteDomain: true)
        ]))
        let table = StateExpr.variable("table")
        let key = StateExpr.value(.string("key-first"))
        let entry = StateExpr.value(.string("entry-first"))
        let scope = ParserSession.TypedFacadeScope.empty.extending(binding: "table", to: table,
            shape: .dictionary(.named("Key"), .named("Entry")))
        let cases: [(String, StateExpr?)] = [
            ("table.updatingValue(.first, forKey: .first)", .partialFunctionOverriding(table, key: key, value: entry)),
            ("table.removingValue(forKey: .first)", .functionRemovingKey(table, key: key)),
            ("table.removingValue(forKey: .first).keys.contains(.first)",
             .in(key, .domain(.functionRemovingKey(table, key: key)))),
            ("table.updatingValue(.first)", nil),
            ("table.updatingValue(.first, for: .first)", nil),
            ("table.removingValue(.first)", nil),
            ("table.removingValue(.first, forKey: .first)", nil)
        ]
        for (source, expected) in cases {
            #expect(parser.decodeTypedFacadeValue(ExprSyntax(stringLiteral: source), scope: scope) == expected, "\(source)")
        }
    }

    @Test("an insertion maps the key to the value whether or not it was present; a removal ignores an absent key")
    func runTimeOperations() {
        let table = [1: 10, 2: 20]
        #expect(_NativeMachineOperations.functionInserting(table, key: 3, value: 30) == [1: 10, 2: 20, 3: 30])
        #expect(_NativeMachineOperations.functionInserting(table, key: 2, value: 30) == [1: 10, 2: 30])
        #expect(_NativeMachineOperations.functionRemoving(table, key: 2) == [1: 10])
        #expect(_NativeMachineOperations.functionRemoving(table, key: 3) == table)
        #expect(_NativeMachineOperations.functionRemoving([Int: Int](), key: 3).isEmpty)
        #expect(_NativeMachineOperations.functionDomain(table, contains: 2))
        #expect(!_NativeMachineOperations.functionDomain(table, contains: 3))
    }
}
