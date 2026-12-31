/// A binding to an identified value has the same identity as the value.
extension Binding: @preconcurrency Identifiable where Value: Identifiable {
    public var id: Value.ID { wrappedValue.id }
}

/// Direct subscripts follow the collection's indices. Keyed containers
/// use element(at:initial:id:) instead, to follow a row through moves.
extension Binding: Sequence, @preconcurrency Collection where Value: MutableCollection {
    public typealias Element = Binding<Value.Element>
    public typealias Index = Value.Index
    public typealias Indices = Value.Indices

    public var startIndex: Index { wrappedValue.startIndex }
    public var endIndex: Index { wrappedValue.endIndex }
    public var indices: Indices { wrappedValue.indices }
    public func index(after i: Index) -> Index { wrappedValue.index(after: i) }
    public func index(_ i: Index, offsetBy distance: Int) -> Index { wrappedValue.index(i, offsetBy: distance) }
    public func distance(from start: Index, to end: Index) -> Int { wrappedValue.distance(from: start, to: end) }

    public subscript(position: Index) -> Element {
        let last = LastValueBox(wrappedValue[position])
        return Element(get: {
            let values = wrappedValue
            if values.indices.contains(position) { last.value = values[position] }
            return last.value
        }, set: { element, transaction in
            var values = wrappedValue
            guard values.indices.contains(position) else { return }
            values[position] = element
            last.value = element
            self.transaction(transaction).wrappedValue = values
        }).transaction(transaction)
    }
}

extension Binding: @preconcurrency BidirectionalCollection where Value: MutableCollection & BidirectionalCollection {
    public func index(before i: Index) -> Index { wrappedValue.index(before: i) }
}

extension Binding: @preconcurrency RandomAccessCollection where Value: MutableCollection & RandomAccessCollection {}
