import Foundation

/// What leaves the NAS for one save or share, decided before a single byte moves.
///
/// A Live Photo keeps its video only on the way to Photos, the one destination with a public
/// way to rebuild the pair (`PHAssetCreationRequest`, `.pairedVideo`). The share sheet has
/// none: handed the two files, AirDrop and Messages deliver a photo and a stray clip, which is
/// worse than the photo alone.
struct ExportPlan: Equatable {
    struct Entry: Equatable {
        let item: Item
        let pairedVideo: Item?
    }

    let entries: [Entry]

    init(_ items: [Item], companions: [Item.ID: Item], toPhotos: Bool) {
        let hidden = Set(companions.values.map(\.id))
        var seen = Set<Item.ID>()
        var entries: [Entry] = []
        for item in items where !item.isDirectory && !hidden.contains(item.id) {
            guard seen.insert(item.id).inserted else { continue }
            let video = companions[item.id].flatMap { $0.kind == .video ? $0 : nil }
            entries.append(Entry(item: item,
                                 pairedVideo: toPhotos && item.kind == .image ? video : nil))
        }
        self.entries = entries
    }
}

/// The folders `ReadOnlyTransport.file` leaves behind, one per download, so the original keeps
/// its real name in the share sheet. Nothing here can reach past them: a path is only removed
/// when it is a UUID-named folder sitting directly in the temporary directory.
enum TemporaryDownloads {
    static func discard(_ file: URL,
                        under root: URL = FileManager.default.temporaryDirectory) {
        let folder = file.deletingLastPathComponent().standardizedFileURL
        guard isDownloadFolder(folder, under: root) else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Whatever a crash or a kill left behind last time. Only called before anything starts
    /// downloading, so no folder in flight can be swept from under its owner.
    static func sweep(_ root: URL = FileManager.default.temporaryDirectory) {
        let manager = FileManager.default
        guard let children = try? manager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil) else { return }
        for child in children where isDownloadFolder(child.standardizedFileURL, under: root) {
            try? manager.removeItem(at: child)
        }
    }

    static func isDownloadFolder(_ folder: URL, under root: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return folder.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
                == root.standardizedFileURL.resolvingSymlinksInPath()
            && UUID(uuidString: folder.lastPathComponent) != nil
            && FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }
}
