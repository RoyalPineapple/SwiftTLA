import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OrderedPairModel {
    typealias Coordinate = Pair<Int, Int>

    private(set) var coordinates: Set<Coordinate> = Set([Pair(first: 2, second: 7)])
    private(set) var encoded = 0

    @TLAName("Encode") @Action mutating func encode() throws {
        let coordinate = try #oneOf(coordinates)
        let reversed = Pair<Int, Int>(first: coordinate.second, second: coordinate.first)
        encoded = 10 * reversed.first + reversed.second
    }
}
