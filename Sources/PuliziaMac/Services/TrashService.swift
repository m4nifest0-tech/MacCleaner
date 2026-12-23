import Foundation

/// Punto unico per spostare elementi nel Cestino e, solo su richiesta esplicita, svuotarlo.
/// Lo spostamento nel Cestino è reversibile; `emptyTrash` invece è una cancellazione
/// permanente e viene invocata solo per la voce "Cestino" selezionata a mano dall'utente.
enum TrashService {
    struct Failure: Identifiable {
        let id = UUID()
        let path: URL
        let underlyingError: Error
    }

    /// Esito di un'operazione di pulizia: cosa non è riuscito e quanti byte sono stati
    /// davvero liberati (mai la somma delle dimensioni *richieste*).
    struct CleanResult {
        var failures: [Failure] = []
        var freedBytes: Int64 = 0
        /// Parte di `freedBytes` già registrata nelle statistiche quando PuliziaMac aveva
        /// spostato quegli stessi elementi nel Cestino.
        var alreadyCountedBytes: Int64 = 0

        /// Byte da aggiungere alle statistiche senza contare due volte lo stesso elemento.
        var newlyFreedBytes: Int64 { freedBytes - alreadyCountedBytes }
    }

    enum TrashError: Error {
        /// `emptyTrash` rifiuta qualunque cartella che non si chiami `.Trash`.
        case notATrashFolder
    }

    /// Sposta i percorsi indicati nel Cestino. Ritorna gli eventuali fallimenti invece di
    /// interrompere l'intera operazione al primo errore, così l'utente vede cosa non è
    /// riuscito a spostare (es. permessi mancanti) e cosa invece è stato ripulito.
    static func moveToTrash(_ paths: [URL], ledger: TrashLedger = .shared) -> [Failure] {
        var failures: [Failure] = []
        for path in paths {
            do {
                let inode = TrashLedger.inode(of: path)
                var trashedURL: NSURL?
                try FileManager.default.trashItem(at: path, resultingItemURL: &trashedURL)
                if let inode, let trashedURL {
                    ledger.record(trashedURL: trashedURL as URL, inode: inode)
                }
            } catch {
                failures.append(Failure(path: path, underlyingError: error))
            }
        }
        return failures
    }

    /// Svuota davvero il Cestino: elimina in modo PERMANENTE ogni voce di primo livello di
    /// `trash`, ma non la cartella `.Trash` stessa (Finder si aspetta che esista).
    /// I byte liberati sono calcolati voce per voce e solo per quelle effettivamente eliminate.
    static func emptyTrash(
        at trash: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"),
        ledger: TrashLedger = .shared
    ) -> CleanResult {
        var result = CleanResult()
        let fm = FileManager.default

        // Rete di sicurezza: questa funzione cancella tutto ciò che sta nella cartella.
        guard trash.lastPathComponent == ".Trash" else {
            result.failures.append(Failure(path: trash, underlyingError: TrashError.notATrashFolder))
            return result
        }

        let entries: [URL]
        do {
            // Niente `.skipsHiddenFiles`: anche `.DS_Store` e simili vanno rimossi.
            entries = try fm.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil, options: [])
        } catch {
            // Tipicamente manca Full Disk Access: il Cestino non è leggibile.
            result.failures.append(Failure(path: trash, underlyingError: error))
            return result
        }

        for entry in entries {
            let size = (try? FileSizeScanner.size(of: entry)) ?? 0
            let alreadyCounted = ledger.contains(entry)
            do {
                try fm.removeItem(at: entry)
                result.freedBytes += size
                if alreadyCounted { result.alreadyCountedBytes += size }
            } catch {
                result.failures.append(Failure(path: entry, underlyingError: error))
            }
        }
        ledger.prune(trash: trash, keeping: result.failures.map(\.path))
        return result
    }

    /// Pulisce gli elementi scelti: la voce di categoria `.trash` viene svuotata (permanente),
    /// tutte le altre spostate nel Cestino. Evita di passare `~/.Trash` a `trashItem`, che
    /// non svuoterebbe nulla ma verrebbe comunque contato come spazio liberato.
    ///
    /// Il Cestino va svuotato PRIMA di spostarci gli altri elementi: nell'ordine inverso
    /// cache e file appena spostati verrebbero eliminati definitivamente insieme al resto,
    /// senza possibilità di recupero, e contati due volte.
    ///
    /// `move` è sostituibile solo per i test, così non toccano il Cestino reale.
    static func clean(
        _ items: [CleanableItem],
        ledger: TrashLedger = .shared,
        move: ([URL], TrashLedger) -> [Failure] = { moveToTrash($0, ledger: $1) }
    ) -> CleanResult {
        var result = CleanResult()

        for trash in items where trash.category == .trash {
            let emptied = emptyTrash(at: trash.path, ledger: ledger)
            result.failures += emptied.failures
            result.freedBytes += emptied.freedBytes
            result.alreadyCountedBytes += emptied.alreadyCountedBytes
        }

        let toMove = items.filter { $0.category != .trash }
        let failures = move(toMove.map(\.path), ledger)
        let failedPaths = Set(failures.map(\.path))
        result.failures += failures
        result.freedBytes += toMove.filter { !failedPaths.contains($0.path) }.reduce(0) { $0 + $1.sizeBytes }
        return result
    }
}
