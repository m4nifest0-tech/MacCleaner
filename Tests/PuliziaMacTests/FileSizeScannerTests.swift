import Foundation
import Testing
@testable import PuliziaMac

struct FileSizeScannerTests {
    /// Crea `<tmp>/<uuid>/` con dentro un file normale e un pacchetto finto (`Fake.app`)
    /// che contiene a sua volta un file da 100 KB.
    private func makeFixture() throws -> (root: URL, package: URL, plainSize: Int, packageSize: Int) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let package = root.appendingPathComponent("Fake.app")
        let macOSDir = package.appendingPathComponent("Contents/MacOS")
        try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)

        let plainSize = 10_000
        let packageSize = 100_000
        try Data(repeating: 1, count: plainSize).write(to: root.appendingPathComponent("plain.bin"))
        try Data(repeating: 2, count: packageSize).write(to: macOSDir.appendingPathComponent("Fake"))
        return (root, package, plainSize, packageSize)
    }

    @Test func fixtureIsReallyAPackage() throws {
        // Guardia: se macOS non considerasse `Fake.app` un pacchetto, gli altri test
        // passerebbero anche con il bug (falso positivo).
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let isPackage = try fixture.package.resourceValues(forKeys: [.isPackageKey]).isPackage
        #expect(isPackage == true)
    }

    @Test func directorySizeIncludesPackageContents() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let total = try FileSizeScanner.size(ofDirectory: fixture.root)

        // Prima del fix il pacchetto contava 0 e il totale era ~ plainSize.
        #expect(total >= Int64(fixture.plainSize + fixture.packageSize))
    }

    @Test func packageScannedDirectlyIsNotZero() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let size = try FileSizeScanner.size(ofDirectory: fixture.package)
        #expect(size >= Int64(fixture.packageSize))
        #expect(try FileSizeScanner.size(of: fixture.package) == size)
    }
}

struct TrashServiceTests {
    /// Crea `<tmp>/<uuid>/.Trash` con un file, una cartella annidata e un pacchetto finto.
    private func makeTrash() throws -> (container: URL, trash: URL, contentSize: Int) {
        let fm = FileManager.default
        let container = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let trash = container.appendingPathComponent(".Trash")
        let package = trash.appendingPathComponent("Old.app/Contents/MacOS")
        let nested = trash.appendingPathComponent("folder/sub")
        try fm.createDirectory(at: package, withIntermediateDirectories: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)

        try Data(repeating: 1, count: 50_000).write(to: trash.appendingPathComponent("file.bin"))
        try Data(repeating: 2, count: 100_000).write(to: package.appendingPathComponent("Old"))
        try Data(repeating: 3, count: 20_000).write(to: nested.appendingPathComponent("deep.bin"))
        try Data().write(to: trash.appendingPathComponent(".DS_Store"))
        return (container, trash, 170_000)
    }

    @Test func emptyTrashRemovesEverythingButKeepsTheFolder() throws {
        let fm = FileManager.default
        let fixture = try makeTrash()
        defer { try? fm.removeItem(at: fixture.container) }

        let result = TrashService.emptyTrash(at: fixture.trash)

        #expect(result.failures.isEmpty)
        #expect(fm.fileExists(atPath: fixture.trash.path))
        #expect(try fm.contentsOfDirectory(atPath: fixture.trash.path).isEmpty)
        // I byte liberati includono anche il contenuto del pacchetto.
        #expect(result.freedBytes >= Int64(fixture.contentSize))
    }

    @Test func emptyTrashRefusesFoldersNotNamedTrash() throws {
        let fm = FileManager.default
        let fixture = try makeTrash()
        defer { try? fm.removeItem(at: fixture.container) }

        let result = TrashService.emptyTrash(at: fixture.container)

        #expect(result.failures.count == 1)
        #expect(result.freedBytes == 0)
        #expect(fm.fileExists(atPath: fixture.trash.path))
    }

    @Test func emptyTrashOnMissingFolderReportsFailure() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(".Trash")
        let result = TrashService.emptyTrash(at: missing)
        #expect(result.failures.count == 1)
        #expect(result.freedBytes == 0)
    }

    @Test func cleaningTrashItemEmptiesItInsteadOfMovingIt() throws {
        let fm = FileManager.default
        let fixture = try makeTrash()
        defer { try? fm.removeItem(at: fixture.container) }

        let item = CleanableItem(path: fixture.trash, category: .trash, sizeBytes: 999, isDirectory: true)
        let result = TrashService.clean([item])

        #expect(result.failures.isEmpty)
        #expect(fm.fileExists(atPath: fixture.trash.path))
        #expect(try fm.contentsOfDirectory(atPath: fixture.trash.path).isEmpty)
        // Conta i byte realmente eliminati, non `sizeBytes` della voce.
        #expect(result.freedBytes >= Int64(fixture.contentSize))
        #expect(result.freedBytes != 999)
    }

    /// Registro isolato, per non toccare le preferenze reali.
    private func makeLedger() -> TrashLedger {
        TrashLedger(defaults: UserDefaults(suiteName: "TrashLedgerTests-\(UUID().uuidString)")!)
    }

    @Test func emptyTrashDoesNotCountTwiceItemsMovedByTheApp() throws {
        let fixture = try makeTrash()
        defer { try? FileManager.default.removeItem(at: fixture.container) }
        let ledger = makeLedger()
        let moved = fixture.trash.appendingPathComponent("Old.app")
        ledger.record(trashedURL: moved, inode: try #require(TrashLedger.inode(of: moved)))

        let result = TrashService.emptyTrash(at: fixture.trash, ledger: ledger)

        #expect(result.failures.isEmpty)
        #expect(result.freedBytes >= Int64(fixture.contentSize))
        // Old.app (100 KB) era già contata; file.bin e deep.bin (70 KB) no.
        #expect(result.alreadyCountedBytes >= 100_000)
        #expect(result.newlyFreedBytes >= 70_000)
        #expect(result.newlyFreedBytes == result.freedBytes - result.alreadyCountedBytes)
    }

    @Test func ledgerIgnoresADifferentFileWithTheSameName() throws {
        let fixture = try makeTrash()
        defer { try? FileManager.default.removeItem(at: fixture.container) }
        let ledger = makeLedger()
        let file = fixture.trash.appendingPathComponent("file.bin")
        ledger.record(trashedURL: file, inode: try #require(TrashLedger.inode(of: file)) + 1)

        #expect(!ledger.contains(file))
        #expect(TrashService.emptyTrash(at: fixture.trash, ledger: ledger).alreadyCountedBytes == 0)
    }

    @Test func pruneForgetsDeletedItemsAndKeepsRemainingOnes() throws {
        let fixture = try makeTrash()
        defer { try? FileManager.default.removeItem(at: fixture.container) }
        let ledger = makeLedger()
        let file = fixture.trash.appendingPathComponent("file.bin")
        let folder = fixture.trash.appendingPathComponent("folder")
        for url in [file, folder] {
            ledger.record(trashedURL: url, inode: try #require(TrashLedger.inode(of: url)))
        }

        ledger.prune(trash: fixture.trash, keeping: [folder])

        #expect(!ledger.contains(file))
        #expect(ledger.contains(folder))
    }

    @Test func cleanEmptiesTrashBeforeMovingOtherItems() throws {
        let fm = FileManager.default
        let fixture = try makeTrash()
        defer { try? fm.removeItem(at: fixture.container) }
        let cache = fixture.container.appendingPathComponent("cache.bin")
        try Data(repeating: 4, count: 30_000).write(to: cache)
        let destination = fixture.trash.appendingPathComponent("cache.bin")

        let result = TrashService.clean([
            CleanableItem(path: cache, category: .appCaches, sizeBytes: 30_000, isDirectory: false),
            CleanableItem(path: fixture.trash, category: .trash, sizeBytes: 1, isDirectory: true)
        ], ledger: makeLedger(), move: { paths, _ in
            for path in paths { try? fm.moveItem(at: path, to: destination) }
            return []
        })

        #expect(result.failures.isEmpty)
        // Regressione: con l'ordine inverso la cache appena spostata veniva eliminata
        // definitivamente insieme al resto del Cestino.
        #expect(try fm.contentsOfDirectory(atPath: fixture.trash.path) == ["cache.bin"])
    }
}
