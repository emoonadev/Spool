import Testing
@testable import KasetiOS

@Suite("Array.unseen(in:)")
struct ArrayUnseenTests {
    private struct Row: Identifiable, Equatable {
        let id: String
        var note = ""
    }

    @Test("Items already in the array are dropped")
    func dropsKnownIds() {
        let base = [Row(id: "a"), Row(id: "b")]
        let result = base.unseen(in: [Row(id: "b", note: "again"), Row(id: "c")])
        #expect(result.map(\.id) == ["c"])
    }

    @Test("The order of the incoming items is kept")
    func keepsOrder() {
        let result = [Row(id: "a")].unseen(in: [Row(id: "z"), Row(id: "a"), Row(id: "m")])
        #expect(result.map(\.id) == ["z", "m"])
    }

    @Test("A repeat inside the incoming page is kept")
    func keepsRepeatsInsideIncoming() {
        let result = [Row(id: "a")].unseen(in: [Row(id: "x"), Row(id: "x")])
        #expect(result.map(\.id) == ["x", "x"])
    }

    @Test("An empty array keeps every incoming item")
    func emptyBase() {
        let incoming = [Row(id: "a"), Row(id: "b")]
        #expect([Row]().unseen(in: incoming) == incoming)
    }

    @Test("Nothing incoming gives nothing")
    func emptyIncoming() {
        #expect([Row(id: "a")].unseen(in: []).isEmpty)
    }
}
