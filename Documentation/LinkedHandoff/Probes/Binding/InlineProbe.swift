struct Inventory { var stock: Int }
struct Endpoint<M> { let value: M }
struct Store {
    private var _inventory: Endpoint<Inventory>
    var inventory: Inventory = Inventory(stock: 1) {
        @storageRestrictions(initializes: _inventory) init(initialValue) {
            _inventory = Endpoint(value: initialValue)
        }
        @available(*, unavailable, message: "Use the projection")
        get { fatalError() }
    }
}
