struct Inventory { var stock: Int }
struct Endpoint<M> { let value: M }
struct Store {
    private var _inventory: Endpoint<Inventory> = Endpoint(value: Inventory(stock: -1))
    var inventory: Inventory {
        @storageRestrictions(initializes: _inventory) init(initialValue) {
            _inventory = Endpoint(value: initialValue)
        }
        @available(*, unavailable, message: "Use the projection")
        get { fatalError() }
    }
    init(stock: Int) { self.inventory = Inventory(stock: stock) }
}
