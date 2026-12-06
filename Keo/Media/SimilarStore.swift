import Foundation
import SQLite3

/// SQLite tells the library "I own this buffer, copy it" with this sentinel.
private let transientText = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// The Vision prints, in a file of their own: `similar.sqlite`, next to the index and never
/// inside it. They are derived data, rebuilt from thumbnails, and at 1.5 KB a photo they would
/// weigh several times the index; « Tout relire depuis zéro » has no reason to touch them.
///
/// Keyed on name + size like `file_by_identity`, so a renamed folder costs nothing. A print
/// is only comparable to one made the same way — same Vision revisions, same thumbnail size —
/// so each row carries its `version`; rows of another version are dropped at opening and
/// computed again, on the model of `readerVersion`.
actor SimilarStore {
    static let shared = SimilarStore()

    private var db: OpaquePointer?
    private var ready = false
    private let home: URL?
    private let version: String

    init(directory: URL? = nil, version: String = FeaturePrinter.version) {
        home = directory
        self.version = version
    }

    enum Failure: LocalizedError {
        case open(String)
        case write(String)

        var errorDescription: String? {
            switch self {
            case .open(let detail): return "Empreintes illisibles : \(detail)"
            case .write(let detail): return "Écriture des empreintes impossible : \(detail)"
            }
        }
    }

    private func open() throws {
        guard !ready else { return }
        let folder = home ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Keo", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("similar.sqlite")
        guard sqlite3_open_v2(url.path, &db,
                              SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
                              nil) == SQLITE_OK else {
            throw Failure.open(message)
        }
        try exec("PRAGMA journal_mode = WAL")
        try exec("PRAGMA synchronous = NORMAL")
        try exec("""
            CREATE TABLE IF NOT EXISTS print (
              name       TEXT    NOT NULL,
              size       INTEGER NOT NULL,
              version    TEXT    NOT NULL,
              vector     BLOB    NOT NULL,
              aesthetics REAL,
              faces      REAL,
              PRIMARY KEY (name, size)
            ) WITHOUT ROWID
            """)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try prepare("DELETE FROM print WHERE version != ?1", into: &statement)
        bind(statement, 1, version)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw Failure.write(message) }
        ready = true
    }

    /// Every print of the current version. At 1.5 KB each the whole library is about 29 MB,
    /// read once per duel or per home summary and let go.
    func prints() throws -> [PrintKey: PhotoPrint] {
        try open()
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try prepare("SELECT name, size, vector, aesthetics, faces FROM print", into: &statement)
        var found: [PrintKey: PhotoPrint] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let raw = sqlite3_column_text(statement, 0) else { continue }
            let bytes = Int(sqlite3_column_bytes(statement, 2))
            guard bytes > 0, bytes % 2 == 0, let blob = sqlite3_column_blob(statement, 2) else {
                continue
            }
            var vector = [Float16](repeating: 0, count: bytes / 2)
            _ = vector.withUnsafeMutableBytes { memcpy($0.baseAddress!, blob, bytes) }
            func real(_ column: Int32) -> Float? {
                sqlite3_column_type(statement, column) == SQLITE_NULL
                    ? nil : Float(sqlite3_column_double(statement, column))
            }
            found[PrintKey(name: String(cString: raw), size: sqlite3_column_int64(statement, 1))] =
                PhotoPrint(vector: vector, aesthetics: real(3), faces: real(4))
        }
        return found
    }

    /// Which of these still need a print.
    func missing(among items: [Item]) throws -> [Item] {
        let known = Set(try keys())
        return items.filter { !known.contains(PrintKey($0)) }
    }

    func keys() throws -> [PrintKey] {
        try open()
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try prepare("SELECT name, size FROM print", into: &statement)
        var found: [PrintKey] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let raw = sqlite3_column_text(statement, 0) else { continue }
            found.append(PrintKey(name: String(cString: raw), size: sqlite3_column_int64(statement, 1)))
        }
        return found
    }

    func save(_ prints: [PrintKey: PhotoPrint]) throws {
        try open()
        guard !prints.isEmpty else { return }
        try exec("BEGIN IMMEDIATE")
        do {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            try prepare("""
                INSERT OR REPLACE INTO print (name, size, version, vector, aesthetics, faces)
                VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                """, into: &statement)
            for (key, print) in prints {
                sqlite3_reset(statement)
                bind(statement, 1, key.name)
                sqlite3_bind_int64(statement, 2, key.size)
                bind(statement, 3, version)
                _ = print.vector.withUnsafeBytes {
                    sqlite3_bind_blob(statement, 4, $0.baseAddress, Int32($0.count), transientText)
                }
                for (column, value) in [(Int32(5), print.aesthetics), (6, print.faces)] {
                    if let value { sqlite3_bind_double(statement, column, Double(value)) }
                    else { sqlite3_bind_null(statement, column) }
                }
                guard sqlite3_step(statement) == SQLITE_DONE else { throw Failure.write(message) }
            }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    // MARK: Plumbing

    private var message: String {
        db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "inconnu"
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.write(message) }
    }

    private func prepare(_ sql: String, into statement: inout OpaquePointer?) throws {
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw Failure.write(message)
        }
    }

    private func bind(_ statement: OpaquePointer?, _ index: Int32, _ text: String) {
        sqlite3_bind_text(statement, index, text, -1, transientText)
    }
}
