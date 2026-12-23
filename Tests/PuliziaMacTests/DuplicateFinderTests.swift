import Foundation
import Testing
@testable import PuliziaMac

struct DuplicateFinderTests {
    @Test func findsIdenticalFilesAcrossSubfolders() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let content = Data("contenuto duplicato di prova".utf8)
        let uniqueContent = Data("contenuto diverso".utf8)

        let fileA = root.appendingPathComponent("a.txt")
        let fileB = root.appendingPathComponent("sub/b.txt")
        let fileC = root.appendingPathComponent("c.txt")
        try FileManager.default.createDirectory(at: fileB.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: fileA)
        try content.write(to: fileB)
        try uniqueContent.write(to: fileC)

        let groups = try await DuplicateFinder.find(in: [root])

        #expect(groups.count == 1)
        #expect(groups.first?.files.count == 2)
        let foundPaths = Set((groups.first?.files.map(\.path) ?? []).map { $0.resolvingSymlinksInPath() })
        #expect(foundPaths == Set([fileA, fileB].map { $0.resolvingSymlinksInPath() }))
    }

    @Test func noDuplicatesWhenAllFilesDiffer() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data("uno".utf8).write(to: root.appendingPathComponent("1.txt"))
        try Data("due".utf8).write(to: root.appendingPathComponent("2.txt"))

        let groups = try await DuplicateFinder.find(in: [root])
        #expect(groups.isEmpty)
    }

    @Test func sha256IsStableForSameContent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let file1 = root.appendingPathComponent("1.bin")
        let file2 = root.appendingPathComponent("2.bin")
        let data = Data(repeating: 0x42, count: 5 * 1024 * 1024) // forza più chunk da 1MB
        try data.write(to: file1)
        try data.write(to: file2)

        #expect(DuplicateFinder.sha256(of: file1) == DuplicateFinder.sha256(of: file2))
    }

    private func withTemporaryFolder(_ body: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(root)
    }

    @Test func hardlinksToTheSameFileAreNotDuplicates() async throws {
        try await withTemporaryFolder { root in
            let original = root.appendingPathComponent("a.bin")
            try Data(repeating: 1, count: 1_000).write(to: original)
            try FileManager.default.linkItem(at: original, to: root.appendingPathComponent("b.bin"))

            let groups = try await DuplicateFinder.find(in: [root])
            #expect(groups.isEmpty)
        }
    }

    @Test func hardlinkedFileCountsOnceNextToARealCopy() async throws {
        try await withTemporaryFolder { root in
            let original = root.appendingPathComponent("a.bin")
            let copy = root.appendingPathComponent("copy.bin")
            let content = Data(repeating: 1, count: 1_000)
            try content.write(to: original)
            try FileManager.default.linkItem(at: original, to: root.appendingPathComponent("b.bin"))
            try content.write(to: copy)

            let groups = try await DuplicateFinder.find(in: [root])
            let group = try #require(groups.first)
            #expect(group.files.count == 2)
            #expect(group.reclaimableBytes == 1_000)

            let linkedFiles = group.files.filter(\.hasOtherHardlinks)
            let linked = try #require(linkedFiles.first)
            #expect(linkedFiles.count == 1)
            #expect(group.freedBytes(removing: [linked.path]) == 0)
        }
    }

    @Test func overlappingFoldersDoNotMakeAFileItsOwnDuplicate() async throws {
        try await withTemporaryFolder { root in
            let sub = root.appendingPathComponent("sub")
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 1_000).write(to: sub.appendingPathComponent("a.bin"))

            let groups = try await DuplicateFinder.find(in: [root, sub])
            #expect(groups.isEmpty)
        }
    }

    @Test func filesDifferingOnlyAfterTheHeadAreNotDuplicates() async throws {
        try await withTemporaryFolder { root in
            var content = Data(repeating: 7, count: DuplicateFinder.headLength * 3)
            try content.write(to: root.appendingPathComponent("a.bin"))
            try content.write(to: root.appendingPathComponent("b.bin"))
            content[content.count - 1] = 8
            try content.write(to: root.appendingPathComponent("c.bin"))

            let groups = try await DuplicateFinder.find(in: [root])
            #expect(groups.count == 1)
            #expect(Set(groups.first?.files.map(\.path.lastPathComponent) ?? []) == ["a.bin", "b.bin"])
        }
    }

    @Test(arguments: [DuplicateFinder.headLength - 1, DuplicateFinder.headLength, DuplicateFinder.headLength + 1])
    func findsDuplicatesAroundTheHeadLength(size: Int) async throws {
        try await withTemporaryFolder { root in
            try Data(repeating: 7, count: size).write(to: root.appendingPathComponent("a.bin"))
            try Data(repeating: 7, count: size).write(to: root.appendingPathComponent("b.bin"))
            let groups = try await DuplicateFinder.find(in: [root])
            #expect(groups.map(\.files.count) == [2])
        }
    }

    @Test func sha256MatchesKnownValueAndRejectsMissingFile() async throws {
        try await withTemporaryFolder { root in
            let file = root.appendingPathComponent("abc")
            try Data("abc".utf8).write(to: file)
            #expect(DuplicateFinder.sha256(of: file) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
            #expect(DuplicateFinder.sha256(of: root.appendingPathComponent("missing")) == nil)
        }
    }

    @Test func stopsWhenTaskIsCancelled() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await DuplicateFinder.find(in: [FileManager.default.temporaryDirectory])
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    /// Su APFS `copyItem` crea un clone: due percorsi, gli stessi blocchi.
    @Test func apfsClonesAreNotReclaimableOneAtATime() async throws {
        try await withTemporaryFolder { root in
            let original = root.appendingPathComponent("a.bin")
            let clone = root.appendingPathComponent("b.bin")
            try Data(repeating: 1, count: 1_000_000).write(to: original)
            // `clonefile` fallisce sui volumi che non supportano i cloni: lì non c'è nulla da provare.
            guard clonefile(original.path, clone.path, 0) == 0 else { return }

            let groups = try await DuplicateFinder.find(in: [root])
            let group = try #require(groups.first)
            #expect(group.files.count == 2)
            #expect(group.files.allSatisfy { group.hasClone(of: $0) })
            #expect(group.reclaimableBytes == 0)
            #expect(group.freedBytes(removing: Set(group.files.map(\.path))) == 1_000_000)
        }
    }
}

struct DuplicateGroupTests {
    private func file(_ name: String, _ storage: StorageID, hasOtherHardlinks: Bool = false) -> DuplicateFile {
        DuplicateFile(path: URL(fileURLWithPath: "/tmp/\(name)"), sizeBytes: 100, storage: storage, hasOtherHardlinks: hasOtherHardlinks)
    }

    @Test func clonesShareTheirSpace() {
        let cloneA = file("a", .clone(device: 1, id: 7))
        let cloneB = file("b", .clone(device: 1, id: 7))
        let copy = file("c", .clone(device: 1, id: 8))
        let group = DuplicateGroup(id: "x", sizeBytes: 100, files: [cloneA, cloneB, copy])

        #expect(group.reclaimableBytes == 100)
        #expect(group.freedBytes(removing: [cloneA.path]) == 0)
        #expect(group.freedBytes(removing: [cloneA.path, cloneB.path]) == 100)
        #expect(group.freedBytes(removing: [copy.path]) == 100)
        #expect(group.hasClone(of: cloneA))
        #expect(!group.hasClone(of: copy))
    }

    @Test func sameCloneIDOnDifferentVolumesIsNotShared() {
        let group = DuplicateGroup(id: "x", sizeBytes: 100, files: [
            file("a", .clone(device: 1, id: 7)), file("b", .clone(device: 2, id: 7))
        ])
        #expect(group.reclaimableBytes == 100)
    }

    @Test func nothingIsReclaimableWhenEveryCopyHasOtherHardlinks() {
        let group = DuplicateGroup(id: "x", sizeBytes: 100, files: [
            file("a", .file(device: 1, inode: 1), hasOtherHardlinks: true),
            file("b", .file(device: 1, inode: 2), hasOtherHardlinks: true)
        ])
        #expect(group.reclaimableBytes == 0)
    }
}
