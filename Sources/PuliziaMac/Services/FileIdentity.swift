import Foundation

/// Identifica un file per ciò che occupa su disco, non per il suo percorso: hardlink e
/// cloni APFS sono percorsi diversi che condividono gli stessi blocchi.
struct FileIdentity: Hashable, Sendable {
    let device: UInt64
    let inode: UInt64
    /// Numero di hardlink al file, in qualunque punto del volume.
    let linkCount: Int

    init?(of url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        device = UInt64(truncatingIfNeeded: info.st_dev)
        inode = UInt64(truncatingIfNeeded: info.st_ino)
        linkCount = Int(info.st_nlink)
    }
}

enum APFSClone {
    /// Identificatore del flusso di dati del file: i cloni completi l'uno dell'altro (es.
    /// creati con "Duplica" nel Finder) hanno lo stesso valore. `nil` se il volume non lo
    /// supporta. Vedi ATTR_CMNEXT_CLONEID in `man 2 getattrlist`.
    static func cloneID(of url: URL) -> UInt64? {
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        // Con FSOPT_ATTR_CMN_EXTENDED il campo forkattr contiene gli attributi CMNEXT.
        request.forkattr = attrgroup_t(ATTR_CMNEXT_CLONEID)

        // Risposta: lunghezza (4 byte), attribute_set_t con gli attributi davvero
        // restituiti (5 campi da 4 byte, forkattr è l'ultimo), clone ID (8 byte).
        let forkAttrOffset = 20
        let cloneIDOffset = 24
        var buffer = [UInt8](repeating: 0, count: 32)
        let options = UInt32(FSOPT_NOFOLLOW) | UInt32(FSOPT_ATTR_CMN_EXTENDED)
        guard getattrlist(url.path, &request, &buffer, buffer.count, options) == 0 else { return nil }

        return buffer.withUnsafeBytes { raw in
            let length = raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
            let returned = raw.loadUnaligned(fromByteOffset: forkAttrOffset, as: UInt32.self)
            guard Int(length) >= raw.count, returned & UInt32(ATTR_CMNEXT_CLONEID) != 0 else { return nil }
            let id = raw.loadUnaligned(fromByteOffset: cloneIDOffset, as: UInt64.self)
            return id == 0 ? nil : id
        }
    }
}
