import XCTest
@testable import AIScout

/// On-device image cache (SPEC §11): store, resolve, delete.
final class ImageCacheTests: XCTestCase {
    private var cache: ImageCache!

    override func setUp() {
        super.setUp()
        cache = ImageCache(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageCacheTests-\(UUID().uuidString)", isDirectory: true))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: cache.directory)
        super.tearDown()
    }

    func testStoreWritesFileAndReturnsBareFileName() throws {
        let id = UUID()
        let data = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let reference = try cache.store(data, id: id)

        XCTAssertEqual(reference, "\(id.uuidString).jpg")
        XCTAssertFalse(reference.contains("/"))
        XCTAssertEqual(try Data(contentsOf: cache.url(for: reference)), data)
    }

    func testDirectoryIsExcludedFromBackup() throws {
        _ = try cache.store(Data([1]), id: UUID())
        let values = try cache.directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testReferenceCannotEscapeDirectory() {
        let url = cache.url(for: "../../etc/passwd")
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL,
                       cache.directory.standardizedFileURL)
    }

    func testRemoveDeletesOneFile() throws {
        let first = try cache.store(Data([1]), id: UUID())
        _ = try cache.store(Data([2]), id: UUID())
        cache.remove(first)
        XCTAssertEqual(cache.fileCount(), 1)
        cache.remove("missing.jpg") // no throw, no crash
    }

    func testRemoveAllDeletesEverythingAndToleratesMissingDirectory() throws {
        try cache.removeAll() // directory does not exist yet
        _ = try cache.store(Data([1]), id: UUID())
        _ = try cache.store(Data([2]), id: UUID())
        try cache.removeAll()
        XCTAssertEqual(cache.fileCount(), 0)
    }
}
