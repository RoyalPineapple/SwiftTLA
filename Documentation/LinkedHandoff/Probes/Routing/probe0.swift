
@TLAModel
struct Client {
    @Linked var inventory: Inventory

    @Action mutating func refresh() throws {
        try $inventory.send(.refresh)
    }
}
