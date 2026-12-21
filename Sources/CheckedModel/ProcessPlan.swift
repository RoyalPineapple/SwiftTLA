extension Model.Process {
    /// Native control locations and exported steps both need unique names for
    /// labels reused in different procedures. Reserve authored names first.
    package static func formalLocations(_ labels: [String], escaping: (String) -> Bool = { _ in false }) -> [String] {
        let counts = Dictionary(grouping: labels, by: { $0 }).mapValues(\.count)
        var used = Set(labels)
        return labels.enumerated().map { index, source in
            guard counts[source, default: 0] > 1 || escaping(source) else { return source }
            var name = "__pcal_location_\(index)"
            while !used.insert(name).inserted { name += "_" }
            return name
        }
    }

    /// What remains of the process when the machine calls the author's step itself.
    /// The arguments and the paths out of the call are the same checked statements
    /// that the gate splices into the corresponding action.
    package struct Plan: Hashable, Sendable {
        package struct Local: Hashable, Sendable {
            package let field: FieldID
            package let name: String
            package var storageName: String { "process_\(name)" }
            package let type: ModelType
            /// The start of a loop, or nil until a step gives this value.
            package let start: Int?
            package init(field: FieldID, name: String, type: ModelType, start: Int?) {
                self.field = field
                self.name = name
                self.type = type
                self.start = start
            }
        }

        /// A suspended void procedure has one call site. The native snapshot may
        /// expose its parameters and return location even though its turns are inlined.
        package struct Frame: Hashable, Sendable {
            package let procedure: String
            package let arguments: [Expr]
            package let resume: Int?

            package init(procedure: String, arguments: [Expr], resume: Int?) {
                self.procedure = procedure
                self.arguments = arguments
                self.resume = resume
            }
        }

        /// The innermost procedure returns to a turn in its caller. Follow those
        /// return sites to recover the stack, newest frame first.
        package func frames(at index: Int) -> [Frame]? {
            var stack: [Frame] = []
            var next: Int? = index
            while let site = next {
                guard turns.indices.contains(site), stack.count < turns.count else { return nil }
                guard let frame = turns[site].frame else { break }
                stack.append(frame)
                next = frame.resume
            }
            return stack
        }

        package struct Turn: Hashable, Sendable {
            /// The step's formal label inside its procedure, before disambiguation.
            package let sourceLabel: String
            package let fairness: Model.Fairness
            package let frame: Frame?
            /// The last bindings are the arguments of the author's method, in order.
            package let bindings: [Stmt]
            package let result: FieldID?
            package let conditional: Bool
            package let completed: [Stmt]
            package let otherwise: [Stmt]?

            package init(
                sourceLabel: String, fairness: Model.Fairness, frame: Frame?, bindings: [Stmt], result: FieldID?,
                conditional: Bool, completed: [Stmt], otherwise: [Stmt]?
            ) {
                self.sourceLabel = sourceLabel
                self.fairness = fairness
                self.frame = frame
                self.bindings = bindings
                self.result = result
                self.conditional = conditional
                self.completed = completed
                self.otherwise = otherwise
            }
        }

        /// An optional Boolean tested immediately has three exits. It needs no
        /// storage unless the process also reads the value in another expression.
        package func immediateDecision(_ turn: Turn) -> (yes: [Stmt], no: [Stmt], absent: [Stmt])? {
            guard turn.conditional, let result = turn.result, let absent = turn.otherwise,
                  turn.completed.count == 1, case .branch(let test, let yes, let no, _) = turn.completed[0],
                  case .apply(.optionalUnwrap, _) = test.kind, test.readFields == [result.index] else { return nil }
            var reads = 0
            for other in turns {
                for statement in other.bindings + other.completed + (other.otherwise ?? []) {
                    for value in statement.expressions where value.readFields.contains(result.index) {
                        reads += 1
                        if reads > 1 { return nil }
                    }
                }
            }
            return (yes, no, absent)
        }

        package var storedLocals: [Local] {
            let immediate: Set<FieldID> = Set(turns.compactMap { immediateDecision($0) == nil ? nil : $0.result })
            return locals.filter { !immediate.contains($0.field) }
        }

        package let entry: Int?
        package let locals: [Local]
        package let turns: [Turn]
        /// Existing per-member fields that also hold the result of a turn.
        package let forwarded: [FieldID: String]
        package init(entry: Int?, locals: [Local], turns: [Turn], forwarded: [FieldID: String] = [:]) {
            self.forwarded = forwarded
            self.entry = entry
            self.locals = locals
            self.turns = turns
        }
    }
}
