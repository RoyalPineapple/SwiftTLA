@testable import SwiftTLA
import Testing

struct LinkedPartitionTests {
    @Test("The first reply agrees but only one continuation can accept a second input")
    func delayedRefusal() throws {
        // 0 and 1 lead to 2 and 3. Only 2 can take a second step. 4 has the same future as 0.
        let result = try LinkedPartition.run(.init(observations: [0, 0, 0, 0, 0],
            offsets: [0, 1, 2, 3, 3, 4], labels: [0, 0, 0, 0], targets: [2, 3, 3, 2]))
        #expect(result.done)
        #expect(result.blocks == [0, 1, 1, 3, 0])
    }
}
