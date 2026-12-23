import Foundation

/// Unico punto dell'app che lancia processi esterni.
///
/// - stdout e stderr vengono svuotati mentre il processo gira: leggerli solo dopo la
///   sua uscita lo bloccherebbe per sempre appena l'output supera il buffer della pipe
///   (circa 64 KB), perché il processo resterebbe in attesa di poter scrivere.
/// - Nessun thread del pool cooperativo resta fermo ad aspettare: l'attesa è asincrona.
/// - Allo scadere del timeout o all'annullamento del task il processo riceve SIGTERM e,
///   se non esce, SIGKILL.
enum ProcessRunner {
    struct Output: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    enum Failure: LocalizedError {
        case launchFailed(String)
        case timedOut

        var errorDescription: String? {
            switch self {
            case .launchFailed(let message): return message
            case .timedOut: return nil
            }
        }
    }

    /// - Parameters:
    ///   - timeout: secondi concessi al processo; `nil` per le operazioni di durata
    ///     imprevedibile (richiesta di password, aggiornamenti).
    ///   - cancellable: `false` per i comandi che modificano il sistema: interromperli a
    ///     metà (es. `brew upgrade`, `codesign`) lascerebbe uno stato incoerente.
    static func run(
        _ launchPath: String,
        _ arguments: [String],
        timeout: TimeInterval?,
        cancellable: Bool = true
    ) async throws -> Output {
        let execution = ProcessExecution(launchPath: launchPath, arguments: arguments)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                execution.start(continuation: continuation, timeout: timeout)
            }
        } onCancel: {
            if cancellable { execution.stop(reason: CancellationError()) }
        }
    }

    /// Lo stdout del comando, oppure `nil` se non parte, scade o esce con un errore.
    static func successfulOutput(
        _ launchPath: String,
        _ arguments: [String],
        timeout: TimeInterval?,
        cancellable: Bool = true
    ) async -> String? {
        guard let output = try? await run(launchPath, arguments, timeout: timeout, cancellable: cancellable),
              output.exitCode == 0 else { return nil }
        return output.stdout
    }
}

/// Stato di una singola esecuzione. Uscita del processo, lettura delle pipe, timeout e
/// annullamento arrivano da thread diversi: ogni accesso allo stato passa da `lock`.
private final class ProcessExecution: @unchecked Sendable {
    /// Attesa massima della chiusura delle pipe dopo l'uscita del processo: un suo
    /// processo figlio rimasto in background può tenerle aperte a tempo indeterminato.
    private static let pipeDrainGrace: TimeInterval = 1
    /// Tempo concesso al processo per uscire dopo SIGTERM, prima di SIGKILL.
    private static let killGrace: TimeInterval = 2

    private let lock = NSLock()
    private let process = Process()
    private let outPipe = Pipe()
    private let errPipe = Pipe()

    private var continuation: CheckedContinuation<ProcessRunner.Output, Error>?
    private var outData = Data()
    private var errData = Data()
    private var openPipes = 2
    private var readers: [DispatchSourceRead] = []
    private var hasLaunched = false
    private var hasExited = false
    private var stopReason: Error?

    init(launchPath: String, arguments: [String]) {
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = errPipe
    }

    func start(continuation: CheckedContinuation<ProcessRunner.Output, Error>, timeout: TimeInterval?) {
        lock.lock()
        // Il task può essere stato annullato prima ancora del lancio.
        if let stopReason {
            lock.unlock()
            continuation.resume(throwing: stopReason)
            return
        }

        process.terminationHandler = { [self] _ in processDidExit() }
        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            lock.unlock()
            continuation.resume(throwing: ProcessRunner.Failure.launchFailed(error.localizedDescription))
            return
        }
        hasLaunched = true
        self.continuation = continuation
        readers = [
            makeReader(for: outPipe) { $0.outData.append(contentsOf: $1) },
            makeReader(for: errPipe) { $0.errData.append(contentsOf: $1) }
        ]
        readers.forEach { $0.resume() }
        lock.unlock()

        if let timeout {
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.stop(reason: ProcessRunner.Failure.timedOut)
            }
        }
    }

    func stop(reason: Error) {
        lock.lock()
        defer { lock.unlock() }
        guard !hasExited, stopReason == nil else { return }
        stopReason = reason
        guard hasLaunched, process.isRunning else { return }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.killGrace) { [weak self] in
            self?.killIfStillRunning()
        }
    }

    private func killIfStillRunning() {
        lock.lock()
        defer { lock.unlock() }
        guard !hasExited, process.isRunning else { return }
        kill(process.processIdentifier, SIGKILL)
    }

    private func makeReader(
        for pipe: Pipe,
        append: @escaping (ProcessExecution, ArraySlice<UInt8>) -> Void
    ) -> DispatchSourceRead {
        let descriptor = pipe.fileHandleForReading.fileDescriptor
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .global())
        source.setEventHandler { [self] in
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            // Non blocca: l'evento arriva solo quando ci sono dati o la pipe è chiusa.
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR || errno == EAGAIN { return }

            lock.lock()
            if count > 0 {
                append(self, buffer[..<count])
            } else {
                source.cancel()
                openPipes -= 1
            }
            lock.unlock()
            if count <= 0 { finishIfComplete(force: false) }
        }
        // Trattiene la pipe: il descrittore deve restare aperto finché la sorgente è attiva.
        source.setCancelHandler { withExtendedLifetime(pipe) {} }
        return source
    }

    private func processDidExit() {
        lock.lock()
        hasExited = true
        let wasStopped = stopReason != nil
        lock.unlock()

        finishIfComplete(force: wasStopped)
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.pipeDrainGrace) { [weak self] in
            self?.finishIfComplete(force: true)
        }
    }

    /// Conclude l'esecuzione una sola volta, quando il processo è uscito e l'output è
    /// completo (oppure `force`, se non conviene più aspettare il resto dell'output).
    private func finishIfComplete(force: Bool) {
        lock.lock()
        guard hasExited, force || openPipes == 0, let continuation else {
            lock.unlock()
            return
        }
        self.continuation = nil
        let reason = stopReason
        // Chiude la lettura e rompe i cicli di riferimento con i gestori.
        readers.forEach { $0.cancel() }
        readers = []
        let output = ProcessRunner.Output(
            exitCode: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
        lock.unlock()

        process.terminationHandler = nil

        if let reason {
            continuation.resume(throwing: reason)
        } else {
            continuation.resume(returning: output)
        }
    }
}
