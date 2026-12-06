import Foundation

// MARK: - Keo's trash

/// Where Keo puts what the owner asked to be rid of: a folder called « Corbeille Keo » at the
/// root of each volume, visible from the Finder and Freebox OS, emptied by hand. Keo never
/// empties it — there is no route for that anywhere in the app.
///
/// One per volume, because a move across volumes is a copy then a delete on the box's side,
/// and the whole point is that nothing is ever recopied or deleted.
enum KeoTrash {
    static let name = "Corbeille Keo"

    /// The first component of a NAS path — "/NAS/Photos/a.jpg" lives on "NAS". Nil for the
    /// root and for anything that does not split cleanly, never a guess.
    static func volume(of path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts[0].isEmpty, isPlainName(String(parts[1])) else { return nil }
        return String(parts[1])
    }

    static func root(onVolume volume: String) -> String {
        "/" + volume + "/" + name
    }

    /// True for the trash itself and anything inside it, on any volume.
    static func contains(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts[0].isEmpty, isPlainName(String(parts[1])),
              parts[2] == Substring(name) else { return false }
        return parts.dropFirst().allSatisfy { isPlainName(String($0)) }
    }

    /// Where a file of the trash came from, read off its own path: the batch folder is
    /// dropped and the volume put back in front. Nil for anything that is not a file inside a
    /// batch — the trash itself, a batch folder, a file left loose at the trash's root.
    ///
    /// `/NAS/Corbeille Keo/2026-12-06 11h42/Perso/a.jpg` came from `/NAS/Perso/a.jpg`.
    static func original(of path: String) -> String? {
        guard contains(path) else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 5 else { return nil }
        return "/" + parts[1] + "/" + parts[4...].joined(separator: "/")
    }

    /// One path component the box will take literally: no separator, never "." or "..",
    /// which would let a name climb out of the trash.
    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/")
    }
}

// MARK: - What the door accepts

/// A file the box has just listed, carrying its path exactly as the box spelled it.
///
/// There is no public initialiser: the only way to hold one is a fresh `fs/ls` through
/// `TrashTransport.files(in:token:)`. A path rebuilt from the index cannot be moved — two
/// Unicode spellings of « Spécial » are two different files to the box, and a file replaced
/// since the index saw it has to be noticed, not moved. Folders and symbolic links never
/// become one: moving a folder would take a subtree on the strength of one tap, and moving a
/// link moves something other than what the grid showed.
struct ListedFile: Hashable, Sendable {
    /// Decoded, to compare with the index.
    let path: String
    let name: String
    let size: Int64
    let modified: Date?
    /// The box's own base64, the only spelling ever sent back to it.
    fileprivate let boxPath: String

    fileprivate init?(_ entry: BoxEntry) {
        guard entry.type == "file", entry.link != true,
              let path = FreeboxPath.decode(entry.path) else { return nil }
        self.path = path
        self.name = entry.name
        self.size = entry.size ?? 0
        self.modified = entry.modification.map { Date(timeIntervalSince1970: $0) }
        self.boxPath = entry.path
    }
}

/// A folder of Keo's trash that the box has just confirmed exists, is a real directory and
/// not a link. Only `TrashTransport.folder(at:token:)` makes one, after an `fs/info`.
///
/// Every move lands in one of these, so every write Keo can make has one end in the trash by
/// construction: no type here can express moving a photo from one album to another, renaming
/// it, or putting anything over it.
struct TrashFolder: Hashable, Sendable {
    let path: String
    fileprivate let boxPath: String

    fileprivate init?(_ entry: BoxEntry) {
        guard entry.type == "dir", entry.link != true,
              let path = FreeboxPath.decode(entry.path), KeoTrash.contains(path) else { return nil }
        self.path = path
        self.boxPath = entry.path
    }
}

/// A file inside a batch of Keo's trash, as the box has just listed it, carrying the place it
/// came from as its own path in the trash says. Only `TrashTransport.trashedFiles(in:token:)`
/// makes one, so a restore always starts in the trash.
struct TrashedFile: Hashable, Sendable {
    let path: String
    let name: String
    let size: Int64
    /// The full path it had before it was put in the trash.
    let original: String
    fileprivate let boxPath: String

    var originalFolder: String { (original as NSString).deletingLastPathComponent }

    fileprivate init?(_ entry: BoxEntry) {
        guard entry.type == "file", entry.link != true,
              let path = FreeboxPath.decode(entry.path),
              let original = KeoTrash.original(of: path) else { return nil }
        self.path = path
        self.name = entry.name
        self.size = entry.size ?? 0
        self.original = original
        self.boxPath = entry.path
    }
}

/// The folder a trashed file came from, confirmed by `fs/info` as a real directory, not a
/// link, and outside the trash. Only `TrashTransport.originalFolder(of:token:)` makes one,
/// from the file itself: a restore can put a file back where it was, and nowhere else.
///
/// A folder that no longer exists is never recreated — that would be creating a folder
/// outside the trash. The file stays in the trash, and Keo says why.
struct OriginalFolder: Hashable, Sendable {
    let path: String
    fileprivate let boxPath: String

    fileprivate init?(_ entry: BoxEntry) {
        guard entry.type == "dir", entry.link != true,
              let path = FreeboxPath.decode(entry.path), !KeoTrash.contains(path),
              KeoTrash.volume(of: path + "/x") != nil else { return nil }
        self.path = path
        self.boxPath = entry.path
    }
}

struct TrashTaskID: Hashable, Sendable {
    let value: Int
}

/// What `fs/tasks` says about a move. Read for the trace and to know when to look again;
/// never trusted as the outcome — the listings after it are.
struct TrashTask: Sendable {
    let state: String
    let error: String?
    let filesDone: Int?
    let seconds: Int?

    var isOver: Bool { state == "done" || state == "failed" }
}

/// One entry as `fs/ls` and `fs/info` spell it. Private to this file so that nothing else
/// can decode a `ListedFile` or a `TrashFolder` out of bytes it made up.
fileprivate struct BoxEntry: Decodable {
    let path: String
    let name: String
    let type: String
    let size: Int64?
    let modification: TimeInterval?
    let link: Bool?
}

// MARK: - The door

/// The only door that changes the NAS, and it knows one gesture: put a file in Keo's trash,
/// or take it back out to the very place it came from.
///
/// Two routes, written here and nowhere else: `fs/mkdir` to make the trash's folders, and
/// `fs/mv` in "skip" mode, which keeps whatever already sits at the destination. There is no
/// generic request: the routes are a closed enumeration and the bodies are fixed shapes, so a
/// delete, a rename, a copy or an overwrite cannot be expressed without adding them to this
/// type — which `checkKeoOnlyMovesToItsTrash` refuses. Deleting is not a gesture Keo has.
///
/// Reads go through `ReadOnlyTransport`, like every other read.
struct TrashTransport: Sendable {
    let read: ReadOnlyTransport
    let base: URL

    // MARK: Reading

    /// A fresh listing of one folder's files, as the box shows them right now.
    func files(in folder: String, token: String) async throws -> [ListedFile] {
        try await entries(in: folder, token: token).compactMap(ListedFile.init)
    }

    /// The files of a folder of the trash, each knowing where it came from.
    func trashedFiles(in folder: TrashFolder, token: String) async throws -> [TrashedFile] {
        try await entries(in: folder.path, token: token).compactMap(TrashedFile.init)
    }

    private func entries(in folder: String, token: String) async throws -> [BoxEntry] {
        struct Page: Decodable {
            let entries: [BoxEntry]
            let cursor: String?
        }
        var found: [BoxEntry] = []
        var cursor: String?
        var pages = 0
        repeat {
            var suffix = "fs/ls/\(FreeboxPath.encode(folder))?limit=2000"
            if let cursor, let escaped = cursor.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
                suffix += "&cursor=\(escaped)"
            }
            let page = try await read.json(FreeboxPath.url(base: base, suffix: suffix),
                                           token: token, as: Page.self)
            found += page.entries
            cursor = page.entries.isEmpty ? nil : page.cursor
            pages += 1
        } while cursor != nil && pages < 200
        return found
    }

    /// The trash folder at this path if the box confirms it, nil if nothing is there.
    /// Anything else that stands there — a file, a link, a path outside the trash — is
    /// refused rather than taken for a folder.
    func folder(at path: String, token: String) async throws -> TrashFolder? {
        guard KeoTrash.contains(path) else { throw TrashRefusal.outsideTheTrash(path) }
        let url = FreeboxPath.url(base: base, suffix: "fs/info/\(FreeboxPath.encode(path))")
        let entry: BoxEntry
        do {
            entry = try await read.json(url, token: token, as: BoxEntry.self)
        } catch let error as FreeboxError where error.apiCode == "path_not_found" {
            return nil
        }
        guard let folder = TrashFolder(entry) else { throw TrashRefusal.notAFolder(path) }
        return folder
    }

    /// The folder this file came from, if the box confirms it is still a real folder; nil if
    /// nothing is there any more.
    func originalFolder(of file: TrashedFile, token: String) async throws -> OriginalFolder? {
        let path = file.originalFolder
        let url = FreeboxPath.url(base: base, suffix: "fs/info/\(FreeboxPath.encode(path))")
        let entry: BoxEntry
        do {
            entry = try await read.json(url, token: token, as: BoxEntry.self)
        } catch let error as FreeboxError where error.apiCode == "path_not_found" {
            return nil
        }
        guard let folder = OriginalFolder(entry) else { throw TrashRefusal.notAFolder(path) }
        return folder
    }

    func task(_ id: TrashTaskID, token: String) async throws -> TrashTask {
        struct Progress: Decodable {
            let state: String
            let error: String?
            let nfiles_done: Int?
            let duration: Int?
        }
        let url = FreeboxPath.url(base: base, suffix: "fs/tasks/\(id.value)")
        let task = try await read.json(url, token: token, as: Progress.self)
        return TrashTask(state: task.state, error: task.error,
                         filesDone: task.nfiles_done, seconds: task.duration)
    }

    /// Destinations of the moves the box has not finished — queued behind another task,
    /// running, or paused by someone in Freebox OS. A move whose destination is here must not
    /// be judged yet: the listings would call "stayed" a file the box is about to move.
    ///
    /// The box was seen reporting `dst` in clear rather than base64; both are accepted.
    func unfinishedMoves(token: String) async throws -> Set<String> {
        struct Entry: Decodable {
            let type: String
            let state: String
            let dst: String?
        }
        let url = FreeboxPath.url(base: base, suffix: "fs/tasks/")
        let tasks: [Entry]
        do {
            tasks = try await read.json(url, token: token, as: [Entry].self)
        } catch DecodingError.keyNotFound(let key, let context)
                    where key.stringValue == "result" && context.codingPath.isEmpty {
            // The box leaves `result` out entirely when it has no task at all. Anything else
            // that does not decode throws: a list nobody could read is not an empty list.
            tasks = []
        }
        var found: Set<String> = []
        for task in tasks where task.type == "mv" && task.state != "done" && task.state != "failed" {
            guard let dst = task.dst else {
                throw FreeboxError.api(code: "unreadable_task",
                                       message: "Une tâche de la Freebox ne dit pas où elle déplace.")
            }
            found.insert(dst)
            if let decoded = FreeboxPath.decode(dst) { found.insert(decoded) }
        }
        return found
    }

    // MARK: Writing — two gestures, and only into the trash

    /// Creates `/<volume>/Corbeille Keo`. The name is not a parameter.
    func makeTrash(onVolume volume: String, token: String) async throws {
        guard KeoTrash.isPlainName(volume) else { throw TrashRefusal.outsideTheTrash(volume) }
        try await send(.makeFolder, Folder(parent: Data(("/" + volume).utf8).base64EncodedString(),
                                           dirname: KeoTrash.name), token: token)
    }

    /// Creates one folder, one level down, inside a folder of the trash.
    func makeFolder(named name: String, in parent: TrashFolder, token: String) async throws {
        guard KeoTrash.isPlainName(name) else { throw TrashRefusal.outsideTheTrash(name) }
        try await send(.makeFolder, Folder(parent: parent.boxPath, dirname: name), token: token)
    }

    /// Puts freshly listed files into a folder of the trash. "skip" is fixed: whatever already
    /// sits at the destination stays, and the file it would have replaced stays where it was.
    func move(_ files: [ListedFile], into folder: TrashFolder, token: String) async throws -> TrashTaskID {
        guard !files.isEmpty else { throw TrashRefusal.nothingToMove }
        guard !files.contains(where: { KeoTrash.contains($0.path) }) else {
            throw TrashRefusal.alreadyInTheTrash
        }
        struct Started: Decodable { let id: Int }
        let started = try await send(.move, Move(files: files.map(\.boxPath), dst: folder.boxPath),
                                     token: token, as: Started.self)
        return TrashTaskID(value: started.id)
    }

    /// Takes files out of the trash, back into the folder they came from — and only that one.
    /// "skip" again: if something has taken a file's place since, the file stays in the trash.
    func restore(_ files: [TrashedFile], to folder: OriginalFolder, token: String) async throws -> TrashTaskID {
        guard !files.isEmpty else { throw TrashRefusal.nothingToMove }
        guard files.allSatisfy({ Array($0.originalFolder.utf8) == Array(folder.path.utf8) }) else {
            throw TrashRefusal.notItsOrigin(folder.path)
        }
        struct Started: Decodable { let id: Int }
        let started = try await send(.move, Move(files: files.map(\.boxPath), dst: folder.boxPath),
                                     token: token, as: Started.self)
        return TrashTaskID(value: started.id)
    }

    // MARK: The wire

    private enum Route: String {
        case makeFolder = "fs/mkdir/"
        case move = "fs/mv/"
    }

    private struct Folder: Encodable {
        let parent: String
        let dirname: String
    }

    private struct Move: Encodable {
        let files: [String]
        let dst: String
        let mode = "skip"
    }

    private func send(_ route: Route, _ body: some Encodable, token: String) async throws {
        let (data, response) = try await post(route, body, token: token)
        try ReadOnlyTransport.checkStatus(response, body: data)
        try Envelope.check(data)
    }

    private func send<T: Decodable>(_ route: Route, _ body: some Encodable, token: String,
                                    as type: T.Type) async throws -> T {
        let (data, response) = try await post(route, body, token: token)
        try ReadOnlyTransport.checkStatus(response, body: data)
        return try Envelope.unwrap(data, as: type)
    }

    private func post(_ route: Route, _ body: some Encodable,
                      token: String) async throws -> (Data, URLResponse) {
        var call = URLRequest(url: FreeboxPath.url(base: base, suffix: route.rawValue))
        call.httpMethod = "POST"
        call.setValue("application/json", forHTTPHeaderField: "Content-Type")
        call.setValue(token, forHTTPHeaderField: ReadOnlyTransport.authHeader)
        call.httpBody = try JSONEncoder().encode(body)
        return try await read.session.data(for: call)
    }
}

/// The door saying no before anything leaves the phone.
enum TrashRefusal: LocalizedError, Equatable {
    case outsideTheTrash(String)
    case notAFolder(String)
    case alreadyInTheTrash
    case nothingToMove
    case notItsOrigin(String)

    var errorDescription: String? {
        switch self {
        case .outsideTheTrash(let path): return "« \(path) » n'est pas dans la Corbeille Keo."
        case .notAFolder(let path): return "« \(path) » n'est pas un dossier de la Corbeille Keo."
        case .alreadyInTheTrash: return "Ce fichier est déjà dans la Corbeille Keo."
        case .nothingToMove: return "Rien à déplacer."
        case .notItsOrigin(let path): return "Ces fichiers ne viennent pas de « \(path) »."
        }
    }
}
