import Foundation

/// Ricorda quali elementi del Cestino ha spostato PuliziaMac: il loro spazio è già stato
/// contato come "liberato" allo spostamento e non va contato di nuovo allo svuotamento.
///
/// Un elemento è riconosciuto da nome nel Cestino *e* inode: se l'utente svuota dal Finder
/// e poi cestina un altro file con lo stesso nome, quest'ultimo non viene scambiato per il primo.
final class TrashLedger: @unchecked Sendable {
    static let shared = TrashLedger()

    private static let key = "trashLedgerCountedItems"
    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Inode dell'elemento (senza seguire i link simbolici), `nil` se non leggibile.
    static func inode(of url: URL) -> UInt64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value
    }

    /// Registra un elemento appena spostato nel Cestino. L'inode va letto *prima* dello
    /// spostamento: dopo, senza Accesso completo al disco, `~/.Trash` può non essere leggibile.
    func record(trashedURL: URL, inode: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        var entries = load()
        entries[Self.path(trashedURL)] = String(inode)
        defaults.set(entries, forKey: Self.key)
    }

    func contains(_ url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let recorded = load()[Self.path(url)], let inode = Self.inode(of: url) else { return false }
        return recorded == String(inode)
    }

    /// Dopo uno svuotamento restano utili solo le voci che non è stato possibile eliminare.
    func prune(trash: URL, keeping remaining: [URL]) {
        lock.lock()
        defer { lock.unlock() }
        let kept = Set(remaining.map(Self.path))
        let prefix = Self.path(trash) + "/"
        let entries = load().filter { !$0.key.hasPrefix(prefix) || kept.contains($0.key) }
        defaults.set(entries, forKey: Self.key)
    }

    private func load() -> [String: String] {
        defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    /// Percorso senza `/` finale, che le URL di cartelle possono avere o no.
    private static func path(_ url: URL) -> String {
        url.standardizedFileURL.path
    }
}
