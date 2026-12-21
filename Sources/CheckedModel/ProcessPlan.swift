extension Model.Process {
    /// What remains of the process when the machine calls the author's step itself.
    /// The arguments and the paths out of the call are the same checked statements
    /// that the gate splices into the corresponding action.
    package struct Plan: Hashable, Sendable {
        package struct Local: Hashable, Sendable {
            package let field: FieldID
            package let name: String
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

        package struct Turn: Hashable, Sendable {
            /// The last bindings are the arguments of the author's method, in order.
            package let bindings: [Stmt]
            package let result: FieldID?
            package let conditional: Bool
            package let completed: [Stmt]
            package let otherwise: [Stmt]?

            package init(bindings: [Stmt], result: FieldID?, conditional: Bool, completed: [Stmt], otherwise: [Stmt]?) {
                self.bindings = bindings
                self.result = result
                self.conditional = conditional
                self.completed = completed
                self.otherwise = otherwise
            }
        }

        package let entry: Int?
        package let locals: [Local]
        package let turns: [Turn]
        package init(entry: Int?, locals: [Local], turns: [Turn]) {
            self.entry = entry
            self.locals = locals
            self.turns = turns
        }
    }
}
