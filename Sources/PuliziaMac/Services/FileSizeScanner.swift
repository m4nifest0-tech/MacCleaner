import Foundation

/// Helper condiviso per calcolare la dimensione su disco di file e cartelle.
enum FileSizeScanner {
    /// Errore di permesso rilevato durante una scansione (tipicamente manca Full Disk Access).
    struct PermissionDenied: Error {
        let path: URL
    }

    /// Dimensione allocata su disco di un singolo file (non la dimensione logica).
    static func size(ofFile url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
        return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }

    /// Dimensione di un percorso qualunque: file, cartella o pacchetto.
    static func size(of url: URL) throws -> Int64 {
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        return isDirectory ? try size(ofDirectory: url) : try size(ofFile: url)
    }

    /// Dimensione totale ricorsiva di una cartella. Ignora i file che non è possibile leggere
    /// (permessi negati) senza far fallire l'intera scansione, ma segnala se la cartella radice
    /// stessa non è accessibile.
    ///
    /// I pacchetti (`.app`, `.xcarchive`, `.photoslibrary`…) sono cartelle a tutti gli effetti
    /// e il loro contenuto occupa spazio reale: viene sempre conteggiato. Non si usa
    /// `.skipsPackageDescendants`, che li farebbe risultare di 0 byte.
    ///
    /// Se il task viene annullato lancia `CancellationError`.
    static func size(ofDirectory url: URL) throws -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey],
            options: [],
            errorHandler: nil
        ) else {
            throw PermissionDenied(path: url)
        }

        var total: Int64 = 0
        for entry in enumerator {
            try Task.checkCancellation()
            guard let fileURL = entry as? URL else { continue }
            guard let values = try? fileURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey]) else {
                continue
            }
            if values.isDirectory == true { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    /// Elenca le voci di primo livello di una cartella (usato per elencare le sotto-cache per app).
    static func topLevelEntries(of directory: URL) -> [URL] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return entries
    }
}
