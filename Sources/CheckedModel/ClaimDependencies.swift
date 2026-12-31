extension Model {
    /// A record path under one field, using the same indices as Process and Take.
    /// For keyed members the key is another input of the expression.
    package struct MemberPath: Hashable, Sendable {
        package let field: FieldID
        package let path: [Int]
        package init(field: FieldID, path: [Int]) {
            self.field = field
            self.path = path
        }
    }

    package enum ClaimInput: Hashable, Sendable {
        case field(MemberPath), keys(MemberPath), next(MemberPath), nextKeys(MemberPath), setting(SettingID)
        case constant(ConstantID), helper(HelperID), enabled(ActionID), memberEnabled(MemberOfferID)
    }

    /// Keep a shortest path to an input for diagnostics. Source locations never
    /// take part in the equality or the ordering of the inputs themselves.
    package struct InputOrigin: Sendable {
        package let via: [ClaimInput]
        package let span: SourceSpan
    }

    package struct ClaimInputs: Sendable {
        package var fields: Set<FieldID> = []
        package var nextFields: Set<FieldID> = []
        package var settings: Set<SettingID> = []
        package var enabled: Set<ActionID> = []
        package var memberEnabled: Set<MemberOfferID> = []
        package var members: Set<MemberPath> = []
        package var keySets: Set<MemberPath> = []
        package var positions: Set<MemberPath> = []
        package var carried: Set<MemberPath> = []
        package var effects: Set<MemberPath> = []
        package var scheduler: Set<MemberPath> = []

        private mutating func classify(_ path: MemberPath, storage: Field.Storage, rest: ArraySlice<Int>, keysOnly: Bool) {
            switch storage {
            case .state: break
            case .position: positions.insert(path)
            case .carried: carried.insert(path)
            case .effects: effects.insert(path)
            case .queue, .linked: scheduler.insert(path)
            case .owned(let parts):
                members.insert(path)
                if let index = rest.first, parts.indices.contains(index) {
                    classify(path, storage: parts[index], rest: rest.dropFirst(), keysOnly: keysOnly)
                } else if !keysOnly {
                    // A read of an entire member includes all its hidden storage.
                    for part in parts { classify(path, storage: part, rest: [], keysOnly: false) }
                }
            }
        }

        fileprivate init(_ reads: Dictionary<ClaimInput, InputOrigin>.Keys, fields stored: [Field]) {
            for input in reads {
                switch input {
                case .field(let path), .keys(let path), .next(let path), .nextKeys(let path):
                    let keysOnly = input == .keys(path) || input == .nextKeys(path)
                    if input == .next(path) || input == .nextKeys(path) { nextFields.insert(path.field) } else { fields.insert(path.field) }
                    if keysOnly { keySets.insert(path) }
                    classify(path, storage: stored[path.field.index].storage, rest: path.path[...], keysOnly: keysOnly)
                case .setting(let id): settings.insert(id)
                case .enabled(let id): enabled.insert(id)
                case .memberEnabled(let id): memberEnabled.insert(id)
                case .constant, .helper: break
                }
            }
        }
    }

    /// Calling a Swift getter requires a real owner, even if it reads only a
    /// subset of the owner's settings. Enabledness additionally needs a machine.
    package struct ClaimRequirements: Sendable {
        package let needsConfiguration: Bool
        package let needsSnapshot: Bool
        package let needsMachine: Bool
        package let needsMembers: Bool
    }

    package struct ClaimDependencies: Sendable {
        package let owner: Name
        package let index: Int
        package let name: Name
        package let role: Claim.Role
        package let span: SourceSpan
        package let origin: Claim.Origin
        package var isAuthored: Bool { origin == .authored }
        package let inputs: ClaimInputs
        package let requirements: ClaimRequirements
        package let origins: [ClaimInput: InputOrigin]
    }

    /// The entries line up with `claims`. Build the graph once for the whole
    /// declaration, including branches that a particular run might never take.
    package var claimDependencies: [ClaimDependencies] {
        guard !claims.isEmpty else { return [] }
        let dependencies = ReadGraph(self).resolve()
        let needsMembers = fields.contains { if case .owned = $0.storage { true } else { false } }
        return zip(claims.indices, dependencies).map { index, origins in
            let claim = claims[index]
            let inputs = ClaimInputs(origins.keys, fields: fields)
            let requirements = ClaimRequirements(
                needsConfiguration: !settings.isEmpty,
                needsSnapshot: !inputs.positions.isEmpty || !inputs.carried.isEmpty,
                needsMachine: !inputs.enabled.isEmpty || !inputs.memberEnabled.isEmpty || !inputs.effects.isEmpty || !inputs.scheduler.isEmpty
                    || !inputs.nextFields.isEmpty || claim.origin == .scheduler,
                needsMembers: needsMembers)
            return ClaimDependencies(owner: name, index: index, name: claim.name, role: claim.role, span: claim.span,
                origin: claim.origin, inputs: inputs, requirements: requirements, origins: origins)
        }
    }
}

extension Model {
    /// A finite union over declaration IDs, including self calls. Snapshot each
    /// child before merging it so recursion never aliases the updated element.
    private static func resolve<T>(_ direct: [T], edges: [[Int]], merge: (inout T, T, Int, Int) -> Bool) -> [T] {
        var result = direct
        var changed = true
        while changed {
            changed = false
            for index in result.indices {
                for edge in edges[index] where result.indices.contains(edge) && index != edge {
                    let child = result[edge]
                    if merge(&result[index], child, edge, index) { changed = true }
                }
            }
        }
        return result
    }

    static func helperDependencies(_ helpers: [Helper], direct: KeyPath<Expr, Set<Int>>) -> [Set<Int>] {
        let edges = helpers.map { $0.value.calledHelpers.sorted() }
        return resolve(helpers.map { $0.value[keyPath: direct] }, edges: edges) { parent, child, _, _ in
            let count = parent.count
            parent.formUnion(child)
            return parent.count != count
        }
    }

    private struct ReadGraph {
        typealias Reads = [ClaimInput: InputOrigin]
        let nodes: [ClaimInput]
        let direct: [Reads]
        let postState: [Bool]

        init(_ model: Model) {
            postState = model.claims.map { $0.role.postStateReceiver }
            nodes = model.helpers.indices.map { ClaimInput.helper(HelperID($0)) }
                + model.constants.indices.map { ClaimInput.constant(ConstantID($0)) }
                + model.actions.indices.map { ClaimInput.enabled(ActionID($0)) }
                + model.memberOffers.indices.map { ClaimInput.memberEnabled(MemberOfferID($0)) }
            direct = model.helpers.map { Self.reads([$0.value]) }
                + model.constants.map { Self.reads([$0.value]) }
                + model.actions.map { Self.reads($0.inputs) }
                + model.memberOffers.map { Self.reads($0.inputs) }
                + model.claims.map { Self.reads([$0.condition], next: $0.role.readsMove) }
        }

        func resolve() -> ArraySlice<Reads> {
            let ids = Dictionary(uniqueKeysWithValues: zip(nodes, nodes.indices))
            let edges = direct.map { $0.keys.compactMap { ids[$0] }.sorted() }
            let all = Model.resolve(direct, edges: edges) { parent, child, edge, index in
                var changed = false
                for (read, origin) in child {
                    var input = read
                    if index >= nodes.count, postState[index - nodes.count], case .helper = nodes[edge] {
                        switch read {
                        case .field(let path): input = .next(path)
                        case .keys(let path): input = .nextKeys(path)
                        default: break
                        }
                    }
                    if let previous = parent[input], previous.via.count <= origin.via.count + 1 { continue }
                    parent[input] = .init(via: [nodes[edge]] + origin.via, span: origin.span)
                    changed = true
                }
                return changed
            }
            return all.dropFirst(nodes.count)
        }

        /// All actual arguments are evaluated in the caller's scope. Walking
        /// them at the call site avoids treating a formal or a shadowing local
        /// as a field. Each helper body contributes only its own closed reads.
        private static func reads(_ roots: [Expr], next: Bool = false) -> Reads {
            var result: Reads = [:]
            func visit(_ expr: Expr, path: [Int] = [], keysOnly: Bool = false) {
                func record(_ input: ClaimInput) {
                    if result[input] == nil { result[input] = .init(via: [], span: expr.span) }
                }
                switch expr.kind {
                case .field(let id):
                    let read = MemberPath(field: id, path: path)
                    record(keysOnly ? .keys(read) : .field(read))
                case .parameter(let id) where next:
                    let read = MemberPath(field: FieldID(id.index), path: path)
                    record(keysOnly ? .nextKeys(read) : .next(read))
                case .setting(let id): record(.setting(id))
                case .constant(let id): record(.constant(id))
                case .call(let id, _): record(.helper(id))
                case .enabled(let id, _): record(.enabled(id))
                case .memberEnabled(let id, _): record(.memberEnabled(id))
                case .recordField(let base, let index):
                    return visit(base, path: [index] + path, keysOnly: keysOnly)
                case .apply(let op, let parts) where op == .dictKeys || op == .dictCount || op == .dictIsEmpty:
                    // The set of live copies does not inspect the position of any copy.
                    return visit(parts[0], keysOnly: true)
                case .apply(let op, let parts) where op == .dictValue || op == .dictLookup || op == .optionalUnwrap:
                    visit(parts[0], path: path, keysOnly: keysOnly)
                    for argument in parts.dropFirst() { visit(argument) }
                    return
                default: break
                }
                for child in expr.children { visit(child) }
            }
            for root in roots { visit(root) }
            return result
        }
    }
}
