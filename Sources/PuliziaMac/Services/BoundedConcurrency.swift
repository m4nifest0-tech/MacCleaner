import Foundation

/// Esegue un'operazione di I/O su molti elementi con un parallelismo limitato.
///
/// Le scansioni usano chiamate di sistema bloccanti: un task per ogni elemento
/// occuperebbe tutti i thread del pool cooperativo, rallentando il resto dell'app.
enum BoundedConcurrency {
    /// Mai più di metà dei core, così il pool cooperativo ha sempre thread liberi.
    static let ioLimit = min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))

    /// I risultati sono in ordine di completamento, non in quello di `items`. Se il task
    /// chiamante viene annullato non partono altre operazioni e viene lanciato
    /// `CancellationError`.
    static func map<Item: Sendable, Output: Sendable>(
        _ items: [Item],
        limit: Int = ioLimit,
        priority: TaskPriority = .utility,
        _ operation: @escaping @Sendable (Item) async throws -> Output
    ) async throws -> [Output] {
        try await withThrowingTaskGroup(of: Output.self) { group in
            var pending = items.makeIterator()
            var results: [Output] = []
            results.reserveCapacity(items.count)

            for _ in 0..<max(1, limit) {
                guard let item = pending.next() else { break }
                group.addTask(priority: priority) { try await operation(item) }
            }
            while let result = try await group.next() {
                try Task.checkCancellation()
                results.append(result)
                if let item = pending.next() {
                    group.addTask(priority: priority) { try await operation(item) }
                }
            }
            try Task.checkCancellation()
            return results
        }
    }
}
