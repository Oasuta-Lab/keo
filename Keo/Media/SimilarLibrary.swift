import Foundation

/// What the duel and the home card both start from, read in one go: the library's photos as
/// the index knows them (the pile left out, as everywhere), their prints, what is kept and what
/// is protected. Groups are then a pure function of it, so moving the threshold costs nothing.
struct SimilarLibrary: Sendable {
    let photos: [Item]
    let prints: [PrintKey: PhotoPrint]
    let kept: Set<KeptKey>
    /// Path → why it may never lose: « Favori », « Annotée », « Dans une collection ».
    let protected: [String: String]

    static func load(index: IndexStore = .shared,
                     prints: SimilarStore = .shared) async throws -> SimilarLibrary {
        let photos = try await index.recentMedia(under: FreeboxClient.rootPath, limit: 1_000_000,
                                                 kinds: [.image])
        return SimilarLibrary(photos: photos, prints: try await prints.prints(),
                              kept: try await index.keptKeys(),
                              protected: try await SimilarDuel.protectedReasons(store: index))
    }

    /// The groups a duel goes through: those touching `scope` (the whole library when `nil`),
    /// with at least one photo still open.
    func duel(threshold: Float, scope: Set<String>? = nil) -> SimilarDuel {
        var groups = SimilarGroups.make(photos, prints: prints, threshold: threshold)
        if let scope { groups = SimilarGroups.touching(scope, in: groups) }
        return SimilarDuel.make(groups: groups, kept: kept, protected: Set(protected.keys))
    }

    /// « 61 groupes · jusqu'à 1,2 Go ».
    func summary(threshold: Float, locale: Locale = .current) -> String {
        let duel = duel(threshold: threshold)
        let protectedPaths = Set(protected.keys)
        let bytes = duel.groups.reduce(Int64(0)) {
            $0 + SimilarGroups.freeable($1, protected: protectedPaths)
        }
        return SimilarGroups.summary(groups: duel.groups.count, bytes: bytes, locale: locale)
    }
}
