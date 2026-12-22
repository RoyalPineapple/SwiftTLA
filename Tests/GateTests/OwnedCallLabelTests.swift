import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

struct OwnedCallLabelTests {
    private static let child = """
        @TLAModel struct Child {
            private(set) var chosen = 0
            private(set) var received = 0

            @Action mutating func set(@In(1...2) _ value: Int, @In(0...100) by delta: Int) {
                chosen = value
                received = delta
            }
        }
        """

    private static func source(
        keyed: Bool, arguments: String = "1, by: value", keyType: String = "MemberID<Child>", inputType: String = "MemberID<Child>"
    ) -> String {
        let member = keyed
            ? "@Owned private(set) var children: [\(keyType): Child] = [:]"
            : "@Owned private(set) var child = Child()"
        let insert = keyed ? "@Action mutating func add(_ id: \(inputType)) { children[id] = Child() }" : ""
        let parameter = keyed ? "_ id: \(inputType)" : ""
        let target = keyed ? "children[id]?" : "child"
        return child + """

            @TLAModel struct Owner {
                private(set) var value = 99
                private(set) var observed = 0
                \(member)
                \(insert)

                @Action mutating func invoke(\(parameter)) {
                    \(target).set(\(arguments))
                    observed = value
                }
            }
            """
    }

    private func checked(keyed: Bool) throws -> Model {
        let result = Gate.check(source: Self.source(keyed: keyed), file: "Owner.swift",
            copies: keyed ? ["children": 2] : [:])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == "Owner" })
    }

    @Test(arguments: [false, true])
    func argumentBindingsDoNotShadowTheOwnersFields(keyed: Bool) throws {
        let model = try checked(keyed: keyed)
        let parent = FieldID(try #require(model.fields.firstIndex { $0.name.swift == "value" }))
        let observed = FieldID(try #require(model.fields.firstIndex { $0.name.swift == "observed" }))
        let action = try #require(model.actions.first { $0.name.swift == "invoke" })
        let statements: [Stmt]
        if keyed {
            // Look up the key once. Evaluate the child's arguments only when that copy exists.
            try #require(action.body.count == 3, "\(model.dump(of: action))")
            guard case .local = action.body[0],
                  case .branch(_, let present, let absent, _) = action.body[1] else {
                Issue.record("Expected one key binding before the present-copy branch")
                return
            }
            #expect(absent.isEmpty)
            statements = present
        } else {
            statements = Array(action.body.dropLast())
        }
        try #require(statements.count >= 4, "\(model.dump(of: action))")
        guard case .local(let first, let literal, _) = statements[0],
              case .local(let second, let ownerValue, _) = statements[1],
              case .assign(let destination, let laterRead, _) = action.body.last else {
            Issue.record("Expected argument bindings and the later owner write")
            return
        }
        #expect(first != second)
        #expect(literal.kind == .int(1))
        #expect(ownerValue.kind == .field(parent))
        #expect(destination == observed)
        #expect(laterRead.kind == .field(parent))

        // The child's writes use the captured arguments, never their source names.
        func references(_ expression: Expr, to local: LocalID) -> Bool {
            expression.kind == .local(local) || expression.children.contains { references($0, to: local) }
        }
        let writes = statements.dropFirst(2).compactMap { statement -> Expr? in
            if case .assign(_, let value, _) = statement { return value }
            return nil
        }
        #expect(writes.contains { references($0, to: first) })
        #expect(writes.contains { references($0, to: second) })
    }

    @Test(arguments: [
        ("MemberID<Child>", "SwiftTLA.MemberID<Child>"),
        ("SwiftTLA.MemberID<Child>", "MemberID<Child>"),
        ("MemberID /* key */ <Child>", "SwiftTLA.MemberID /* input */ <Child>"),
        ("SwiftTLA.MemberID /* key */ <Child>", "MemberID /* input */ <Child>")
    ])
    func copyKeyAndInputShareTheSameMemberIDType(keyType: String, inputType: String) throws {
        let result = Gate.check(source: Self.source(keyed: true, keyType: keyType, inputType: inputType), file: "Owner.swift",
            copies: ["children": 2])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Owner" })
        let children = try #require(model.fields.first { $0.name.swift == "children" })
        guard case .dictionary(let key, _) = children.type else {
            Issue.record("Expected owned copies keyed by MemberID")
            return
        }
        #expect(key == .identifier("Child"))
        #expect(model.pools == [.init(model: "Child", size: 2)])
        for name in ["add", "invoke"] {
            let action = try #require(model.actions.first { $0.name.swift == name })
            #expect(action.parameters.map(\.type) == [key])
            #expect(action.parameters.map(\.domain) == [.wholeType])
        }
    }

    @Test(arguments: ["MemberID<Child, Child>", "SwiftTLA.MemberID<Child, Child>", "Foreign.MemberID<Child>"], [false, true])
    func refusesMalformedOrForeignMemberID(type: String, asKey: Bool) {
        let source = Self.source(keyed: true, keyType: asKey ? type : "MemberID<Child>",
            inputType: asKey ? "MemberID<Child>" : type)
        let result = Gate.check(source: source, file: "Owner.swift", copies: ["children": 2])
        #expect(!result.models.contains { $0.name.swift == "Owner" })
        #expect(!result.diagnostics.isEmpty)
    }

    @Test(arguments: [false, true], ["1, wrong: value", "value: 1, by: value", "1, value"])
    func rejectsWrongCallLabels(keyed: Bool, arguments: String) {
        let result = Gate.check(source: Self.source(keyed: keyed, arguments: arguments), file: "Owner.swift",
            copies: keyed ? ["children": 2] : [:])
        #expect(!result.models.contains { $0.name.swift == "Owner" })
        #expect(result.diagnostics.contains { $0.message.lowercased().contains("label") }, "\(result.diagnostics)")
    }
}
