import Foundation

/// Esegue uno script shell con privilegi di amministratore tramite un'unica richiesta
/// di password/Touch ID di sistema (AppleScript `do shell script ... with administrator
/// privileges`). Usato per le poche operazioni che richiedono root: disattivare
/// LaunchAgents di sistema, svuotare la cache DNS.
///
/// Nota: `UniversalAppThinner` prepara da sé il proprio script (più lungo, con gestione
/// d'errore specifica per il gate TCC "Gestione app") e riusa solo `runAppleScript`.
enum ElevatedShell {
    struct Result {
        let success: Bool
        let errorMessage: String?
    }

    static func run(_ scriptLines: [String]) async -> Result {
        let (exitCode, stderr) = await runRaw(scriptLines)
        if exitCode == 0 { return Result(success: true, errorMessage: nil) }
        if stderr.contains("User canceled") || stderr.contains("-128") {
            return Result(success: false, errorMessage: Localization.string("svc.elevation_cancelled", language: AppLanguage.current))
        }
        return Result(success: false, errorMessage: Localization.string("svc.elevation_failed", language: AppLanguage.current))
    }

    static func runRaw(_ scriptLines: [String]) async -> (exitCode: Int32, stderr: String) {
        let scriptFile = FileManager.default.temporaryDirectory.appendingPathComponent("puliziamac_elevated_\(UUID().uuidString).sh")
        do {
            try (["set -e"] + scriptLines).joined(separator: "\n").write(to: scriptFile, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptFile.path)
        } catch {
            return (-1, error.localizedDescription)
        }
        defer { try? FileManager.default.removeItem(at: scriptFile) }

        let shellCommand = "/bin/bash " + shellQuoted(scriptFile.path)
        let appleScriptSource = "do shell script \(appleScriptQuoted(shellCommand)) with administrator privileges"
        return await runAppleScript(appleScriptSource)
    }

    /// Senza timeout, perché la richiesta di password può restare aperta a lungo, e non
    /// annullabile, perché lo script potrebbe essere già a metà delle sue modifiche.
    static func runAppleScript(_ source: String) async -> (exitCode: Int32, stderr: String) {
        do {
            let output = try await ProcessRunner.run("/usr/bin/osascript", ["-e", source], timeout: nil, cancellable: false)
            return (output.exitCode, output.stderr)
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    static func shellQuoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleScriptQuoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
