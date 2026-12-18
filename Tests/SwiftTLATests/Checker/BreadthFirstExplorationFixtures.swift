import SwiftTLA
import SwiftTLAMacros

/// From 1 the frontier doubles each level; 3 and 128 jump to 256, so two paths of different lengths reach it.
@TLAModel
struct ConvergingFrontiers {
    private(set) var node: Int = anyOf(Set([1, 3]))

    @Action("advance") mutating func advance() throws {
        try require(node <= 128)
        if node == 3 || node == 128 {
            node = 256
        } else {
            let branch = try oneOf(0...1)
            node = node * 2 + branch
        }
    }
}
