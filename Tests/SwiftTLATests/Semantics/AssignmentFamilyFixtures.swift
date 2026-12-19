enum AssignmentFamilyFixtures {
    private static let imports = """
        import SwiftTLA
        import SwiftTLAMacros
        """

    static let turns = imports + "\n" + """
        @TLAModel
        struct AssignmentFamilyModel {
            private(set) var x = 2
            private(set) var y = 5
            private(set) var z = 0
            private(set) var tail = 6

        \(copy("equalWrites", second: 3))

        \(copy("differentWrites", second: 7))

        \(nested("nested", rhs: "x + (y + x)"))

        \(nested("parenthesizedNested", rhs: "(x) + ((y) + (x))"))

        \(nested("qualifiedNested", rhs: "self.x + (self.y + self.x)"))

            @TLAName("assignmentTurn") @Process
            private static func run() async throws { try await overflow() }

            @Step private mutating func overflow() {
                z = 9
                x = 9_223_372_036_854_775_807
                y = (x + 1) + 0
                tail = x + 1
            }
        }
        """

    private static func copy(_ action: String, second: Int) -> String {
        """
            @Action mutating func \(action)() {
                x = 3
                z = x
                x = \(second)
                y = x
            }
        """
    }

    private static func nested(_ action: String, rhs: String) -> String {
        """
            @Action mutating func \(action)() {
                x = x + 1
                z = 9
                y = \(rhs)
                x = y
            }
        """
    }

    static let initialization = imports + "\n" + """
        @TLAModel
        struct AssignmentFamilyInitialization {
            let overflow: Int
            private static let maximum = 9_223_372_036_854_775_807

            private(set) var x: Int
            private(set) var y: Int
            private(set) var z: Int

            init(overflow: Int) {
                self.overflow = overflow
                x = overflow == 1 ? Self.maximum : 2
                y = x + 1
                z = y + x
            }

            @Action mutating func clear() { z = 0 }
        }
        """
}
