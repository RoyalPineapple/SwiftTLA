extension Model.Process {
    /// The same process identifies control locations, requests and directed returns.
    package var formalName: String { name.tla ?? name.unescapedSwift }

    /// What an awaited turn hands back to the process function.
    package enum TurnResult: Hashable, Sendable, Codable {
        case unit
        case boolean
        case value
        case optional
        case progressUnit
        case progressBoolean
        case progressValue

        package var mayPend: Bool {
            switch self {
            case .progressUnit, .progressBoolean, .progressValue: true
            case .unit, .boolean, .value, .optional: false
            }
        }
    }

    /// What remains of the process when the machine calls the author's step itself.
    /// The arguments and the paths out of the call are the same checked statements
    /// that the gate splices into the corresponding action.
    package struct Plan: Hashable, Sendable, Codable {
        package struct Local: Hashable, Sendable, Codable {
            package let field: FieldID
            package let name: String
            package var storageName: String { "process_\(name)" }
            package let type: ModelType
            package var storedAsArray: Bool { type.isOptional }
            /// The start of a loop, or nil until a step gives this value.
            package let start: Int?
            /// The author's spelling of the value's type, from the declaration or the step that gives it.
            package let swiftType: String?
            package init(field: FieldID, name: String, type: ModelType, start: Int?, swiftType: String? = nil) {
                self.field = field
                self.name = name
                self.type = type
                self.start = start
                self.swiftType = swiftType
            }
        }

        /// A suspended void procedure has one call site. The native snapshot may
        /// expose its parameters and return location even though its turns are inlined.
        package struct Frame: Hashable, Sendable, Codable {
            /// Keep the declaration identity and its formal stack label together.
            package let owner: Name
            package var procedure: String { owner.tla ?? owner.unescapedSwift }
            package let arguments: [Expr]
            package let resume: Int?

            package init(owner: Name, arguments: [Expr], resume: Int?) {
                self.owner = owner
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

        /// The binding made for a step parameter, distinct from any
        /// same-named local in the process or an enclosing procedure.
        package struct Input: Hashable, Sendable, Codable {
            package let binding: LocalID
            package let name: String
            package let label: String?
            package let type: ModelType

            package init(binding: LocalID, name: String, label: String?, type: ModelType) {
                self.binding = binding
                self.name = name
                self.label = label
                self.type = type
            }
        }

        /// A request issued at the end of a turn. The enclosing process and
        /// turn index identify its caller. Only delivery may fill the result
        /// field and follow the enclosing turn's checked continuation.
        package struct Call: Hashable, Sendable, Codable {
            package let role: String
            package let action: Name
            package var operation: String { action.tla ?? Name.unescaped(action.swift) }
            package var sourceOperation: String { Name.unescaped(action.swift) }
            package let arguments: [Expr]
            package let result: FieldID
            package let waiting: FieldID
            package let span: SourceSpan

            package init(
                role: String, action: Name, arguments: [Expr], result: FieldID, waiting: FieldID, span: SourceSpan
            ) {
                self.role = role
                self.action = action
                self.arguments = arguments
                self.result = result
                self.waiting = waiting
                self.span = span
            }
        }

        /// One synchronous region can carry several live lexical values across
        /// a suspension. Its executable returns their right-nested Pair; each
        /// capture names the field and the checked projection from that value.
        package struct Capture: Hashable, Sendable, Codable {
            package let field: FieldID
            package let path: [Int]

            package init(field: FieldID, path: [Int]) {
                self.field = field
                self.path = path
            }
        }

        /// A method the gate writes in the model's own scope when a step's arguments are more than a kept value, a
        /// literal or the process identifier. It takes the live values the arguments read and calls the step with the
        /// author's argument text, so the machine runs the author's expressions instead of a copy of them.
        package struct Entry: Hashable, Sendable, Codable {
            package let name: String
            /// The process is static, so the argument text reads only what a static method can: the method is static
            /// and takes the model `inout` first.
            package let isStatic: Bool
            /// What the machine passes, in order: a kept value as the `.local` that `bindings` reads it into, or the
            /// process identifier.
            package let arguments: [Expr]

            package init(name: String, isStatic: Bool, arguments: [Expr]) {
                self.name = name
                self.isStatic = isStatic
                self.arguments = arguments
            }
        }

        package struct Turn: Hashable, Sendable, Codable {
            package let isImplicit: Bool
            package let isServiceReply: Bool
            package let call: Call?
            package let captures: [Capture]
            package let capturePayload: String?
            package let method: Name
            package let inputs: [Input]
            package let resultKind: TurnResult
            package let payload: String?
            package var name: String { Name.unescaped(method.swift) }
            /// The step's formal label inside its procedure, before disambiguation.
            package var sourceLabel: String { method.tla ?? name }
            package var action: String {
                frame.map { "procedure.\($0.procedure).\(sourceLabel)" } ?? sourceLabel
            }
            package let fairness: Model.Fairness
            package let frame: Frame?
            /// Caller-local reads and arguments in evaluation order.
            package let bindings: [Stmt]
            /// The method the machine calls in place of the step, when its arguments are more than kept values, literals
            /// and the process identifier.
            package let entry: Entry?

            /// What the machine passes to the step, or to `entry` when there is one, with each argument's label. `read`
            /// gives one value: a kept value's read, a literal, the process identifier, or a `.local` already bound.
            package func arguments<Value>(
                reading read: (Expr, [LocalID: Value]) throws -> Value
            ) rethrows -> [(label: String?, value: Value)]? {
                var bound: [LocalID: Value] = [:]
                var reads: [LocalID: Expr] = [:]
                for statement in bindings {
                    guard case .local(let id, let value, _) = statement else { return nil }
                    reads[id] = value
                    // An entry reads only the kept values it takes. The author's argument text runs in the entry.
                    if entry == nil { bound[id] = try read(value, bound) }
                }
                if let entry {
                    var result: [(String?, Value)] = []
                    for argument in entry.arguments {
                        if case .local(let id) = argument.kind {
                            guard let value = reads[id] else { return nil }
                            result.append((nil, try read(value, [:])))
                        } else {
                            result.append((nil, try read(argument, [:])))
                        }
                    }
                    return result
                }
                var result: [(String?, Value)] = []
                for input in inputs {
                    guard let value = bound[input.binding] else { return nil }
                    result.append((input.label, value))
                }
                return result
            }

            package let result: FieldID?
            /// A request in a `do` whose `catch` reads the error: the step gives the pair (reply, error), the reply goes
            /// to `result` and the error here.
            package let caught: FieldID?
            package let conditional: Bool
            package private(set) var completed: [Stmt]
            package private(set) var otherwise: [Stmt]?
            /// An optional Boolean consumed by this turn has three distinct exits.
            package private(set) var absent: [Stmt]?
            /// The assertions this turn reaches, including inside mutating helpers, in source order.
            package let assertions: [SourceSpan]
            /// The arms selected by a `#oneOf`: an `if` or `guard` through its condition, or an `else`.
            package let choiceArms: [SourceSpan]
            /// The body can ask whether an action is enabled. True when a sibling keeps the body unresolved.
            package var asksEnabledness: Bool
            /// No `await` comes before this turn: the process only passes through its position, inside the step that
            /// moved it there. Swift runs the code from one `await` to the next one reached as one step, so the checker
            /// runs this turn right after the one before it, and the export inlines it there.
            package var passesThrough = false
            /// For a turn the process passes through, the turns it waits at whose step can run this one. The entry,
            /// where the process waits first, lists itself.
            package var chainedFrom: [Int] = []

            /// Where the turn goes next, with the kept values that are dead there cleared (`ProcessReader.passThrough`).
            package mutating func replaceMoves(completed: [Stmt], otherwise: [Stmt]?, absent: [Stmt]?) {
                self.completed = completed
                self.otherwise = otherwise
                self.absent = absent
            }

            package init(
                method: Name, inputs: [Input], resultKind: TurnResult, payload: String?,
                fairness: Model.Fairness, frame: Frame?, entry: Entry? = nil, bindings: [Stmt], result: FieldID?, caught: FieldID? = nil,
                conditional: Bool, completed: [Stmt], otherwise: [Stmt]?, absent: [Stmt]?,
                isImplicit: Bool = false, isServiceReply: Bool = false, call: Call? = nil,
                captures: [Capture] = [], capturePayload: String? = nil,
                assertions: [SourceSpan] = [], choiceArms: [SourceSpan] = [], asksEnabledness: Bool = false
            ) {
                self.isImplicit = isImplicit
                self.isServiceReply = isServiceReply
                self.call = call
                self.captures = captures
                self.capturePayload = capturePayload
                self.method = method
                self.inputs = inputs
                self.resultKind = resultKind
                self.payload = payload
                self.fairness = fairness
                self.frame = frame
                self.bindings = bindings
                self.entry = entry
                self.result = result
                self.caught = caught
                self.conditional = conditional
                self.completed = completed
                self.otherwise = otherwise
                self.absent = absent
                self.assertions = assertions
                self.choiceArms = choiceArms
                self.asksEnabledness = asksEnabledness
            }
        }

        package let entry: Int?
        /// An endless single turn may omit its fixed position from the snapshot.
        package let canOmitPosition: Bool
        package let locals: [Local]
        package var turns: [Turn]
        package var waiting: FieldID? { turns.compactMap(\.call).first?.waiting }
        package let waitingStorageName: String?
        /// Every assertion the turns reach. A helper's assertion is one site, however many turns call it.
        package var assertionSites: [SourceSpan] {
            Set(turns.flatMap(\.assertions)).sorted { $0.utf8.lowerBound < $1.utf8.lowerBound }
        }
        /// Each turn with each of its assertions, in turn order, and the assertion's place in `assertionSites`.
        package var turnAssertions: [(turn: Int, site: Int)] {
            let sites = assertionSites
            return turns.enumerated().flatMap { index, turn in
                turn.assertions.compactMap { sites.firstIndex(of: $0) }.map { (index, $0) }
            }
        }
        package var storesFrames: Bool { turns.contains { $0.frame != nil } }
        /// Existing per-member fields that also hold the result of a turn.
        package let forwarded: [FieldID: String]
        package init(
            entry: Int?, canOmitPosition: Bool, locals: [Local], turns: [Turn], forwarded: [FieldID: String] = [:],
            waitingStorageName: String? = nil
        ) {
            self.canOmitPosition = canOmitPosition
            self.forwarded = forwarded
            self.waitingStorageName = waitingStorageName
            self.entry = entry
            self.locals = locals
            self.turns = turns
        }
    }
}
