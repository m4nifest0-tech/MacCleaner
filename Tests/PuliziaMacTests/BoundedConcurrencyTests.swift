import Foundation
import Testing
@testable import PuliziaMac

struct BoundedConcurrencyTests {
    private actor Gauge {
        private var running = 0
        private(set) var peak = 0
        private(set) var started = 0

        func enter() {
            running += 1
            started += 1
            peak = max(peak, running)
        }
        func leave() { running -= 1 }
    }

    @Test func returnsEveryResultWithoutExceedingTheLimit() async throws {
        let gauge = Gauge()
        let results = try await BoundedConcurrency.map(Array(0..<50), limit: 3) { value in
            await gauge.enter()
            try await Task.sleep(nanoseconds: 2_000_000)
            await gauge.leave()
            return value * 2
        }
        #expect(results.sorted() == (0..<50).map { $0 * 2 })
        #expect(await gauge.peak <= 3)
    }

    @Test func handlesEmptyInput() async throws {
        let results = try await BoundedConcurrency.map([Int]()) { $0 }
        #expect(results.isEmpty)
    }

    @Test func cancellationStopsStartingNewOperations() async throws {
        let gauge = Gauge()
        let task = Task {
            try await BoundedConcurrency.map(Array(0..<1_000), limit: 2) { _ in
                await gauge.enter()
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await gauge.started < 1_000)
    }
}
