import Testing

// An upper bound from the shape of the model, independent of the checker.
// Count the buzzers already on the shelf as an unordered set. The other
// outstanding orders retain their relative order all the way to the shelf.
private func count(buzzers: Int, fillings: Int) -> Int {
    func choose(_ n: Int, _ k: Int) -> Int {
        if k == 0 || k == n { return 1 }
        return choose(n - 1, k - 1) + choose(n - 1, k)
    }

    var total = 0
    var menus = 1
    for out in 0...buzzers {
        var orders = 1
        for pending in 0...out {
            if pending > 0 { orders *= pending }
            let assignments = choose(buzzers, out) * choose(out, pending) * orders
            // Split pending orders among inbox, tickets and replies.
            // A nonempty ticket queue may have its first ticket on the grill.
            var positions = 0
            for tickets in 0...pending {
                let splits = pending - tickets + 1
                positions += tickets == 0 ? splits : 2 * splits
            }
            total += menus * assignments * positions
        }
        menus *= fillings
    }
    return total
}

@Test func countPossibilities() {
    #expect(count(buzzers: 3, fillings: 4) == 11_789)
    #expect(count(buzzers: 5, fillings: 2) == 374_283)
    print("BEGIN counts")
    for (buzzers, fillings) in [(3, 4), (5, 2), (5, 4)] {
        print("\(buzzers) buzzers, \(fillings) fillings, \(count(buzzers: buzzers, fillings: fillings)) combinations")
    }
    print("END counts")
}
