import Foundation

/// I blocchi su disco che contengono i dati di un file.
enum StorageID: Hashable, Sendable {
    case file(device: UInt64, inode: UInt64)
    /// Condivisi da tutti i cloni APFS con lo stesso identificatore.
    case clone(device: UInt64, id: UInt64)
}

struct DuplicateFile: Identifiable, Hashable {
    let id: URL
    let path: URL
    let sizeBytes: Int64
    let storage: StorageID
    /// Vero se altri hardlink puntano allo stesso file: eliminare solo questo percorso
    /// non libera spazio.
    let hasOtherHardlinks: Bool

    init(path: URL, sizeBytes: Int64, storage: StorageID, hasOtherHardlinks: Bool = false) {
        self.id = path
        self.path = path
        self.sizeBytes = sizeBytes
        self.storage = storage
        self.hasOtherHardlinks = hasOtherHardlinks
    }
}

struct DuplicateGroup: Identifiable, Hashable {
    let id: String // hash del contenuto
    let sizeBytes: Int64
    let files: [DuplicateFile]

    /// Spazio recuperabile se si tengono tutte le copie tranne una. I cloni APFS contano
    /// come una copia sola, e le copie con altri hardlink non liberano nulla.
    var reclaimableBytes: Int64 {
        let byStorage = Dictionary(grouping: files, by: \.storage)
        let freeable = byStorage.values.filter { copies in !copies.contains(where: \.hasOtherHardlinks) }.count
        return sizeBytes * Int64(min(freeable, max(byStorage.count - 1, 0)))
    }

    /// Spazio che si libera eliminando i percorsi indicati: i blocchi condivisi da più
    /// cloni si liberano solo quando non ne resta nessuno.
    func freedBytes(removing paths: Set<URL>) -> Int64 {
        let byStorage = Dictionary(grouping: files, by: \.storage)
        let freed = byStorage.values.filter { copies in
            copies.allSatisfy { paths.contains($0.path) && !$0.hasOtherHardlinks }
        }.count
        return sizeBytes * Int64(freed)
    }

    /// Vero se un altro file del gruppo è un clone APFS di questo.
    func hasClone(of file: DuplicateFile) -> Bool {
        files.contains { $0.storage == file.storage && $0.path != file.path }
    }
}
