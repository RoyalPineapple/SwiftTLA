enum DictionaryKeyWitnessLocation: String, CaseIterable, Sendable {
    case sameFile
    case separateFile
}

enum DictionaryKeyExtensionFixture {
    private static func keyDeclaration(formal: Bool) -> String {
        """
        struct Key: Hashable\(formal ? ", FormalCollectionElement" : "") {
            let id: Int
            let group: Bool
        }
        """
    }

    static let plainSwift = """
        enum ExtensionDictionaryKeys {
            \(keyDeclaration(formal: false))
        }
        """

    static let model = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        enum ExtensionDictionaryKeys {
            \(keyDeclaration(formal: true))

            struct State { var entries: [Key: Int] }
            enum Action: String, CaseIterable, Sendable { case insert }

            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, initially: .init(entries: .oneOf(SetExpr<[Key: Int]>.literal(
                    Dictionary<Key, Int>.mapping(over: SetExpr<Key>.literal(Key(id: 1, group: false))) { _ in 11 }
                )))) { state in
                    Do(Action.insert) {
                        state.entries.updateValue(22, forKey: Key(id: 2, group: false))
                    }
                }
            }
        }
        """

    static let nestedModel = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        enum ExtensionDictionaryKeys {
            \(keyDeclaration(formal: true))

            struct Box: Hashable, Sendable {
                var entries: [Key: Int]
                var note: Int
            }
            struct State { var box: Box }
            enum Action: String, CaseIterable, Sendable { case insert }

            static var spec: TLASpec {
                #spec(State.self, actions: Action.self, initially: .init(box: .oneOf(SetExpr<Box>.literal(
                    Box.expression(entries: Dictionary<Key, Int>.mapping(
                        over: SetExpr<Key>.literal(Key(id: 1, group: false))) { _ in 11 }, note: 7)
                )))) { state in
                    Do(Action.insert) {
                        state.box.entries.updateValue(22, forKey: Key(id: 2, group: false))
                    }
                }
            }
        }
        """

    static let witness = """
        extension ExtensionDictionaryKeys.Key {
            static func == (lhs: Self, rhs: Self) -> Bool { lhs.group == rhs.group }
            func hash(into hasher: inout Hasher) { hasher.combine(group) }
        }
        """

    static func declarationFile(_ source: String, at location: DictionaryKeyWitnessLocation?) -> String {
        location == .sameFile ? source + "\n\n" + witness : source
    }

    static func files(declaration: String, client: String, at location: DictionaryKeyWitnessLocation?)
        -> [(name: String, source: String)] {
        var files = [("Client.swift", client), ("KeyModel.swift", declarationFile(declaration, at: location))]
        if location == .separateFile {
            files.append(("KeyWitness.swift", witness))
        }
        return files
    }

    static let swiftClient = #"""
        @main struct Client {
            static func main() {
                let first = ExtensionDictionaryKeys.Key(id: 1, group: false)
                let second = ExtensionDictionaryKeys.Key(id: 2, group: false)
                var dictionary = [first: 11]
                let prior = dictionary.updateValue(22, forKey: second)
                print("Swift keys equal=\(first == second) count=\(dictionary.count) replaced=\(prior == 11)")
            }
        }
        """#

    static let macroClient = observer(nested: false)
    static let nestedMacroClient = observer(nested: true)

    private static func observer(nested: Bool) -> String {
        let variable = nested ? "box" : "entries"
        let storedDictionary = nested ? "machine.state.box.entries" : "machine.state.entries"
        let projectedDictionary = nested ? """
            guard case .record(let box)? = projected, box.value(named: "note") == .int(7) else { return nil }
            return box.value(named: "entries")
            """ : "return projected"
        return #"""
        import SwiftTLA

        @main struct Client {
            typealias Model = ExtensionDictionaryKeys

            static func main() throws {
                let first = Model.Key(id: 1, group: false)
                let second = Model.Key(id: 2, group: false)
                let record1: TLAValue = .record(["group": .bool(false), "id": .int(1)])
                let record2: TLAValue = .record(["group": .bool(false), "id": .int(2)])
                let initial: TLAValue = .function([record1: .int(11)])
                let expected: TLAValue = .function([record1: .int(11), record2: .int(22)])
                let token = TLAStateProjection.Token(validating: "\#(variable)")!
                func formalEntries(of machine: Model.Machine) throws -> TLAValue? {
                    let projected = try machine.formalProjection(of: machine.snapshot).value(for: token)
                    \#(projectedDictionary)
                }

                var formal: FormalDictionary<Model.Key, Int> = [first: 11]
                formal[second] = 22
                print("Formal dictionary exact=\(formal.tlaValue == expected)")

                var machine = try Model.Machine.makeMachine()
                let before = machine.snapshot
                let initialValue = try formalEntries(of: machine)
                print("Model initial exact=\(initialValue == initial)")
                do {
                    try machine.send(.insert)
                } catch let error as TLAStateProjectionDiagnostic {
                    guard case .invalidValue(let path) = error,
                          path == String(reflecting: [Model.Key: Int].self) else { throw error }
                    print("Dictionary projection refused unchanged=\(machine.snapshot == before)")
                    return
                }
                let authored: [Model.Key: Int] = \#(storedDictionary)
                let actual = try formalEntries(of: machine)
                print("Model after count=\(authored.count) exact=\(actual == expected)")
            }
        }
        """#
    }
}
