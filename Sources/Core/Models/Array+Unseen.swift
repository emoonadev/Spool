extension Array where Element: Identifiable {
    /// The items of `incoming` whose `id` is not in this array, in their order; repeats inside `incoming` are kept.
    func unseen(in incoming: [Element]) -> [Element] {
        let known = Set(self.map(\.id))
        return incoming.filter { !known.contains($0.id) }
    }
}
