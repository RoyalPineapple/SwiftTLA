import SwiftTLA
import SwiftTLAMacros

/// Three members in a circle through the holder's handlers: a -> b -> c -> a.
@TLAModel
struct L_Tri {
    @Linked var a = M_NNN()
    @Linked var b = M_NNN()
    @Linked var c = M_NNN()
    private(set) var t = false
    @Action mutating func tick() { t = !t }
    @Action mutating func pokeA() throws { try $a.send(.ring) }
    @Outputs(of: \Self.$a)
    private mutating func aSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done: try $b.send(.ring)
        }
    }
    @Outputs(of: \Self.$b)
    private mutating func bSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done: try $c.send(.ring)
        }
    }
    @Outputs(of: \Self.$c)
    private mutating func cSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done: try $a.send(.ring)
        }
    }
}
