import Foundation
import CryptoKit

/// Trova file duplicati (stesso contenuto) in una o più cartelle scelte dall'utente.
///
/// Procede a stadi, ognuno più costoso del precedente e limitato ai file che il
/// precedente non ha già escluso: dimensione esatta, hash dei primi 64 KB, SHA256
/// dell'intero file. I percorsi che sono hardlink dello stesso file contano una volta sola.
enum DuplicateFinder {
    static let headLength = 64 * 1024

    private struct Candidate: Sendable {
        let url: URL
        let size: Int64
        let identity: FileIdentity
    }

    private struct ContentKey: Hashable, Sendable {
        let size: Int64
        let digest: String
    }

    /// Lancia un errore solo se il task viene annullato: i file illeggibili sono ignorati.
    static func find(in directories: [URL], excludedFolders: [URL] = []) async throws -> [DuplicateGroup] {
        let sameSize = try await BoundedConcurrency.map([directories]) { directories in
            try sameSizeCandidates(in: directories, excludedFolders: excludedFolders)
        }.flatMap { $0 }

        let sameHead = try await groupedByContent(sameSize) { candidate in
            try digest(of: candidate.url, limit: headLength)
        }

        // Per i file che stanno tutti nei primi 64 KB l'hash parziale è già completo.
        var confirmed = sameHead.filter { $0.key.size <= Int64(headLength) }
        let toConfirm = sameHead.filter { $0.key.size > Int64(headLength) }.values.flatMap { $0 }
        let sameContent = try await groupedByContent(toConfirm) { candidate in
            try digest(of: candidate.url)
        }
        confirmed.merge(sameContent) { first, _ in first }

        return confirmed
            .map { key, candidates in
                DuplicateGroup(id: key.digest, sizeBytes: key.size, files: candidates.map(duplicateFile))
            }
            .sorted { $0.reclaimableBytes > $1.reclaimableBytes }
    }

    private static func sameSizeCandidates(in directories: [URL], excludedFolders: [URL]) throws -> [Candidate] {
        var bySize: [Int64: [URL]] = [:]
        let fm = FileManager.default
        for directory in directories {
            guard let enumerator = fm.enumerator(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            while let url = enumerator.nextObject() as? URL {
                try Task.checkCancellation()
                if !excludedFolders.isEmpty, ExclusionMatcher.isExcluded(url, excludedFolders: excludedFolders) {
                    if url.hasDirectoryPath { enumerator.skipDescendants() }
                    continue
                }
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true,
                      let size = values.fileSize, size > 0 else { continue }
                bySize[Int64(size), default: []].append(url)
            }
        }

        return try bySize.filter { $0.value.count > 1 }.flatMap { size, urls -> [Candidate] in
            try Task.checkCancellation()
            let distinct = distinctFiles(urls, size: size)
            return distinct.count > 1 ? distinct : []
        }
    }

    /// Tiene un solo percorso per ogni file fisico. Oltre agli hardlink, evita che un file
    /// risulti duplicato di sé stesso quando le cartelle scelte si sovrappongono.
    private static func distinctFiles(_ urls: [URL], size: Int64) -> [Candidate] {
        var seen: Set<StorageID> = []
        return urls.compactMap { url in
            guard let identity = FileIdentity(of: url),
                  seen.insert(.file(device: identity.device, inode: identity.inode)).inserted else { return nil }
            return Candidate(url: url, size: size, identity: identity)
        }
    }

    /// Raggruppa per dimensione e hash, scartando i file rimasti senza un possibile gemello.
    private static func groupedByContent(
        _ candidates: [Candidate],
        digest: @escaping @Sendable (Candidate) throws -> String?
    ) async throws -> [ContentKey: [Candidate]] {
        let hashed = try await BoundedConcurrency.map(candidates) { candidate in
            (candidate, try digest(candidate))
        }
        var groups: [ContentKey: [Candidate]] = [:]
        for (candidate, digest) in hashed {
            guard let digest else { continue }
            groups[ContentKey(size: candidate.size, digest: digest), default: []].append(candidate)
        }
        return groups.filter { $0.value.count > 1 }
    }

    private static func duplicateFile(_ candidate: Candidate) -> DuplicateFile {
        let identity = candidate.identity
        let storage: StorageID
        if let cloneID = APFSClone.cloneID(of: candidate.url) {
            storage = .clone(device: identity.device, id: cloneID)
        } else {
            storage = .file(device: identity.device, inode: identity.inode)
        }
        return DuplicateFile(
            path: candidate.url,
            sizeBytes: candidate.size,
            storage: storage,
            hasOtherHardlinks: identity.linkCount > 1
        )
    }

    static func sha256(of url: URL) -> String? {
        try? digest(of: url)
    }

    /// SHA256 dei primi `limit` byte, o dell'intero file. `nil` se il file non è leggibile
    /// fino in fondo: un hash parziale farebbe sembrare uguali file diversi. Lancia un
    /// errore solo se il task viene annullato.
    private static func digest(of url: URL, limit: Int = .max) throws -> String? {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }

        // Un unico buffer riusato: con `FileHandle.read` ogni blocco sarebbe un oggetto
        // `Data` in autorelease, trattenuto in memoria fino alla fine del file.
        var buffer = [UInt8](repeating: 0, count: min(limit, 1024 * 1024))
        var hasher = SHA256()
        var remaining = limit
        while remaining > 0 {
            try Task.checkCancellation()
            let count = read(descriptor, &buffer, min(buffer.count, remaining))
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 { break }
            buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[..<count])) }
            remaining -= count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
