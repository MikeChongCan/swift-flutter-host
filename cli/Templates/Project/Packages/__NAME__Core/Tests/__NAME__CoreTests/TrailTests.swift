import Testing
import __NAME__Core

@Test func shortestTrailsComeFirst() {
    let trails = Trail.shortestFirst(Trail.all)
    #expect(trails.map(\.kilometers) == [2, 4, 6])
    #expect(Set(trails.map(\.id)).count == trails.count)
}
