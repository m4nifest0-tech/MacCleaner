import Foundation
import Testing
@testable import PuliziaMac

struct ProcessRunnerTests {
    private func shell(_ script: String, timeout: TimeInterval? = 20, cancellable: Bool = true) async throws -> ProcessRunner.Output {
        try await ProcessRunner.run("/bin/bash", ["-c", script], timeout: timeout, cancellable: cancellable)
    }

    @Test func capturesOutputErrorAndExitCode() async throws {
        let output = try await shell("printf uscita; printf errore >&2; exit 3")
        #expect(output.stdout == "uscita")
        #expect(output.stderr == "errore")
        #expect(output.exitCode == 3)
    }

    /// Più del buffer di una pipe su entrambi i canali: senza lettura durante
    /// l'esecuzione il processo resterebbe bloccato.
    @Test func doesNotBlockOnLargeOutput() async throws {
        let output = try await shell("head -c 1000000 /dev/zero | tr '\\0' o; head -c 1000000 /dev/zero | tr '\\0' e >&2")
        #expect(output.stdout.utf8.count == 1_000_000)
        #expect(output.stderr.utf8.count == 1_000_000)
        #expect(output.exitCode == 0)
    }

    @Test func successfulOutputIsNilOnFailure() async {
        #expect(await ProcessRunner.successfulOutput("/bin/bash", ["-c", "echo x; exit 1"], timeout: 20) == nil)
        #expect(await ProcessRunner.successfulOutput("/nonexistent/tool", [], timeout: 20) == nil)
        #expect(await ProcessRunner.successfulOutput("/bin/bash", ["-c", "true"], timeout: 20) == "")
    }

    @Test func timeoutStopsTheProcess() async {
        let start = Date()
        await #expect(throws: ProcessRunner.Failure.self) { try await shell("exec sleep 30", timeout: 0.3) }
        #expect(Date().timeIntervalSince(start) < 10)
    }

    @Test func timeoutKillsAProcessThatIgnoresTermination() async {
        let start = Date()
        await #expect(throws: ProcessRunner.Failure.self) {
            try await shell("trap '' TERM; while true; do sleep 0.1; done", timeout: 0.5)
        }
        #expect(Date().timeIntervalSince(start) < 15)
    }

    @Test func cancellationStopsTheProcess() async throws {
        let start = Date()
        let task = Task { try await shell("exec sleep 30") }
        try await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(Date().timeIntervalSince(start) < 10)
    }

    @Test func nonCancellableProcessRunsToCompletion() async throws {
        let task = Task { try await shell("sleep 1; printf fine", cancellable: false) }
        try await Task.sleep(nanoseconds: 200_000_000)
        task.cancel()
        let output = try await task.value
        #expect(output.stdout == "fine")
    }

    /// Un figlio in background tiene aperta la pipe: non bisogna aspettarne la fine.
    @Test func doesNotWaitForBackgroundChildren() async throws {
        let start = Date()
        let output = try await shell("sleep 30 & printf fatto")
        #expect(output.stdout == "fatto")
        #expect(Date().timeIntervalSince(start) < 10)
    }
}
