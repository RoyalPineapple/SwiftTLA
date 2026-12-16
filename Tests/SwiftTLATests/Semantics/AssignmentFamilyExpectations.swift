/// Expected observations for the fixed assignment seeds, derived from their authored statements.
enum AssignmentFamilyExpectations {
    enum Field: String, Equatable, Sendable { case x, y, z }

    struct State: Equatable, Sendable {
        let x: Int
        let y: Int
        let z: Int
    }

    enum Writer: Equatable, Sendable {
        case entry
        /// The one-based authored assignment that supplied the value.
        case assignment(Int)
    }

    struct Read: Equatable, Sendable {
        let assignment: Int
        /// The one-based occurrence of a variable read in this RHS, in evaluation order.
        let occurrence: Int
        let field: Field
        let writer: Writer

        init(_ assignment: Int, _ occurrence: Int, _ field: Field, _ writer: Writer) {
            self.assignment = assignment
            self.occurrence = occurrence
            self.field = field
            self.writer = writer
        }
    }

    struct Write: Equatable, Sendable {
        let field: Field
        let value: Int

        init(_ field: Field, _ value: Int) {
            self.field = field
            self.value = value
        }
    }

    enum Outcome: Equatable, Sendable {
        case committed(State)
        case overflow(assignment: Int, operands: [Int], preserved: State)
    }

    struct Turn: Equatable, Sendable {
        let reads: [Read]
        /// Evaluated writes in authored order, including superseded and unread writes.
        let writes: [Write]
        let outcome: Outcome
    }

    enum InitialOutcome: Equatable, Sendable {
        case initialized(State)
        case overflow(initializer: Int, field: Field, operands: [Int])
    }

    struct Initialization: Equatable, Sendable {
        /// Evaluated initializers in dependency order. A state projection reports the prefix by field.
        let writes: [Write]
        let outcome: InitialOutcome
    }
}

extension AssignmentFamilyExpectations {
    static let entry = State(x: 2, y: 5, z: 0)
    static let entryTail = 6

    static let equalWrites = copies(second: 3, usesEarlierWriter: false)
    static let differentWrites = copies(second: 7, usesEarlierWriter: false)
    static let wrongEqualWrites = copies(second: 3, usesEarlierWriter: true)
    static let wrongDifferentWrites = copies(second: 7, usesEarlierWriter: true)

    // x = 3; z = x; x = 3 or 7; y = x.
    // The first write supplies z at assignment 2. The latest write is at
    // assignment 3 and supplies y at assignment 4. Redirecting only that
    // read to assignment 1 preserves (3, 3, 3) in the equal case. In the
    // distinct case it changes (7, 7, 3) to (7, 3, 3).
    private static func copies(second: Int, usesEarlierWriter: Bool) -> Turn {
        let writer: Writer = .assignment(usesEarlierWriter ? 1 : 3)
        let y = usesEarlierWriter ? 3 : second
        return Turn(
            reads: [Read(2, 1, .x, .assignment(1)), Read(4, 1, .x, writer)],
            writes: [Write(.x, 3), Write(.z, 3), Write(.x, second), Write(.y, y)],
            outcome: .committed(State(x: second, y: y, z: 3))
        )
    }

    // z = 9; x = Int.max; y = (x + 1) + 0; tail = x + 1.
    // The first addition fails after reading x from assignment 2. Neither the outer
    // addition nor the later assignment's addition runs. The prior writes remain evidence.
    static let overflow = Turn(
        reads: [Read(3, 1, .x, .assignment(2))],
        writes: [Write(.z, 9), Write(.x, Int.max)],
        outcome: .overflow(assignment: 3, operands: [Int.max, 1], preserved: entry)
    )

    // x = x + 1; z = 9; y = x + (y + x); x = y.
    // The self-read in assignment 1 still sees 2. Assignment 3 takes
    // y from entry and x from assignment 1, giving 3 + (5 + 3) = 11.
    static let nested = Turn(
        reads: [Read(1, 1, .x, .entry), Read(3, 1, .x, .assignment(1)),
                Read(3, 2, .y, .entry), Read(3, 3, .x, .assignment(1)),
                Read(4, 1, .y, .assignment(3))],
        writes: [Write(.x, 3), Write(.z, 9), Write(.y, 11), Write(.x, 11)],
        outcome: .committed(State(x: 11, y: 11, z: 9))
    )

    static let parenthesizedNested = nested

    // When overflow is off, initialize x = 2, y = x + 1 and z = y + x.
    // The dependency chain reads initialized fields, so z is 3 + 2 = 5.
    static let initialSuccess = Initialization(
        writes: [Write(.x, 2), Write(.y, 3), Write(.z, 5)],
        outcome: .initialized(State(x: 2, y: 3, z: 5))
    )

    // When overflow is on, x = Int.max and initializer 2 fails at x + 1.
    // Only x is initialized. No state is returned.
    static let initialOverflow = Initialization(
        writes: [Write(.x, Int.max)],
        outcome: .overflow(initializer: 2, field: .y, operands: [Int.max, 1])
    )
}
