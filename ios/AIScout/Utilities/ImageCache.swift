import Foundation

/// On-device store for the photos behind kept observations (SPEC §11).
///
/// - Files live in `Application Support/ImageCache/`, excluded from iCloud
///   backup and written with file protection — they never leave the phone.
/// - `ProductObservation.imageReference` holds only the bare file name
///   (`<observation-id>.jpg`), never a path or URL, so the store can move
///   with the app container.
/// - Only frames that passed the Level 1 filter are stored; blurry,
///   duplicate and "nothing readable" frames are never written (SPEC §11:
///   avoid unnecessary photos of bystanders).
struct ImageCache: Sendable {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    /// The app's real cache directory.
    static let shared: ImageCache = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask)[0]
        return ImageCache(directory: base.appendingPathComponent("ImageCache", isDirectory: true))
    }()

    /// Writes JPEG data for an observation and returns the reference to
    /// store in `ProductObservation.imageReference`.
    func store(_ jpegData: Data, id: UUID) throws -> String {
        try ensureDirectory()
        let reference = "\(id.uuidString).jpg"
        try jpegData.write(to: url(for: reference),
                           options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return reference
    }

    /// File URL for a stored reference. Only the last path component is
    /// used, so a malformed reference can never escape the cache directory.
    func url(for reference: String) -> URL {
        directory.appendingPathComponent((reference as NSString).lastPathComponent,
                                         isDirectory: false)
    }

    /// Deletes one cached image; a missing file is not an error.
    func remove(_ reference: String) {
        try? FileManager.default.removeItem(at: url(for: reference))
    }

    /// Deletes every cached image, including orphans no observation points
    /// to any more (SPEC §11 "delete cached images").
    func removeAll() throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directory.path) else { return }
        for file in try fileManager.contentsOfDirectory(at: directory,
                                                        includingPropertiesForKeys: nil) {
            try fileManager.removeItem(at: file)
        }
    }

    /// Number of files currently cached (used by tests and the UI).
    func fileCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path).count) ?? 0
    }

    private func ensureDirectory() throws {
        let fileManager = FileManager.default
        guard !fileManager.fileExists(atPath: directory.path) else { return }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var directoryURL = directory
        try directoryURL.setResourceValues(values)
    }
}
