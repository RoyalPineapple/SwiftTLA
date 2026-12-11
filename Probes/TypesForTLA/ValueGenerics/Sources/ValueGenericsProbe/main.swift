/// Runs HourClock and two sizes of the ring, and prints the TLA+ constants each type implies.

let hours = reachable(from: HourClock.initial) { [HourClock.tick($0)].compactMap { $0 } }
print("HourClock: domain \(HourClock.Hour.tlaDomain), \(hours.count) states")

func show<let N: Int>(_ ring: Ring<N>.Type) -> Int {
    let states = reachable(from: Ring<N>.initial) { [Ring<N>.pass($0)].compactMap { $0 } }
    print("Ring<\(N)>: \(states.count) states; .cfg: \(Ring<N>.tla.cfg)")
    return states.count
}

let three = show(Ring<3>.self)
let four = show(Ring<4>.self)
print(Ring<3>.tla.module)

// A ring over N nodes visits contiguous arcs: N starting nodes times N arc lengths.
precondition(hours.count == 12 && three == 9 && four == 16, "unexpected state counts")
print("probe: all results as expected")
