import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct PreferredLevelStart {
    @TLAName("Level") private(set) public var level: Int = anyOf(0...2)
    private(set) public var enabled: Bool = false

    public static var initial: State { .init(level: 1, enabled: false) }

    @Action("advance") mutating func advance() throws {
        try require(level < 2)
        level = 2
    }
}
