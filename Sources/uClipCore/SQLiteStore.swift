import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum SQLiteStoreError: Error, LocalizedError {
    case openFailed(String)
    case executeFailed(String)
    case prepareFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "SQLite open failed: \(msg)"
        case .executeFailed(let msg): return "SQLite execute failed: \(msg)"
        case .prepareFailed(let msg): return "SQLite prepare failed: \(msg)"
        }
    }
}

public final class SQLiteStore: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    public let dbURL: URL

    public init(dbURL: URL) throws {
        self.dbURL = dbURL
        try FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(dbURL.path, &handle, flags, nil) != SQLITE_OK {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
            sqlite3_close(handle)
            throw SQLiteStoreError.openFailed(msg)
        }
        self.db = handle
        try configureAndMigrate()
    }

    deinit {
        lock.lock()
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
        lock.unlock()
    }

    private func configureAndMigrate() throws {
        try execute("PRAGMA journal_mode = WAL;")
        try execute("PRAGMA synchronous = NORMAL;")
        try execute("PRAGMA foreign_keys = ON;")
        try execute("PRAGMA cache_size = -1024;")

        try execute("""
            CREATE TABLE IF NOT EXISTS clip_items (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                type TEXT NOT NULL,
                content_hash TEXT NOT NULL UNIQUE,
                plain_text TEXT NOT NULL DEFAULT '',
                rtf_data BLOB,
                html_data BLOB,
                file_paths_json TEXT NOT NULL DEFAULT '[]',
                blob_path TEXT,
                thumb_path TEXT,
                image_width INTEGER NOT NULL DEFAULT 0,
                image_height INTEGER NOT NULL DEFAULT 0,
                byte_size INTEGER NOT NULL DEFAULT 0,
                ocr_text TEXT NOT NULL DEFAULT '',
                source_app_name TEXT,
                source_bundle_id TEXT,
                is_pinned INTEGER NOT NULL DEFAULT 0,
                is_favorite INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );
            """)

        try execute("CREATE INDEX IF NOT EXISTS idx_clip_items_order ON clip_items (is_pinned DESC, updated_at DESC);")
        try execute("CREATE INDEX IF NOT EXISTS idx_clip_items_type ON clip_items (type, updated_at DESC);")
        try execute("CREATE INDEX IF NOT EXISTS idx_clip_items_favorite ON clip_items (is_favorite, updated_at DESC);")

        // FTS5 virtual table for fast token search; combined with substring filtering for CJK 1-2 char accuracy.
        try execute("""
            CREATE VIRTUAL TABLE IF NOT EXISTS clip_items_fts USING fts5(
                plain_text,
                ocr_text,
                file_paths_json,
                source_app_name,
                content='clip_items',
                content_rowid='id',
                tokenize='unicode61'
            );
            """)

        try execute("""
            CREATE TRIGGER IF NOT EXISTS clip_items_ai AFTER INSERT ON clip_items BEGIN
                INSERT INTO clip_items_fts(rowid, plain_text, ocr_text, file_paths_json, source_app_name)
                VALUES (new.id, new.plain_text, new.ocr_text, new.file_paths_json, COALESCE(new.source_app_name, ''));
            END;
            """)

        try execute("""
            CREATE TRIGGER IF NOT EXISTS clip_items_ad AFTER DELETE ON clip_items BEGIN
                INSERT INTO clip_items_fts(clip_items_fts, rowid, plain_text, ocr_text, file_paths_json, source_app_name)
                VALUES ('delete', old.id, old.plain_text, old.ocr_text, old.file_paths_json, COALESCE(old.source_app_name, ''));
            END;
            """)

        try execute("""
            CREATE TRIGGER IF NOT EXISTS clip_items_au AFTER UPDATE OF plain_text, ocr_text, file_paths_json, source_app_name ON clip_items BEGIN
                INSERT INTO clip_items_fts(clip_items_fts, rowid, plain_text, ocr_text, file_paths_json, source_app_name)
                VALUES ('delete', old.id, old.plain_text, old.ocr_text, old.file_paths_json, COALESCE(old.source_app_name, ''));
                INSERT INTO clip_items_fts(rowid, plain_text, ocr_text, file_paths_json, source_app_name)
                VALUES (new.id, new.plain_text, new.ocr_text, new.file_paths_json, COALESCE(new.source_app_name, ''));
            END;
            """)
    }

    @discardableResult
    public func upsert(_ draft: NewClipDraft, timestamp: Date = Date()) throws -> (item: ClipItem, isNew: Bool) {
        lock.lock()
        defer { lock.unlock() }

        let now = timestamp.timeIntervalSince1970

        if let existing = try fetchItem(byHash: draft.contentHash) {
            let sql = """
                UPDATE clip_items
                SET updated_at = ?,
                    source_app_name = COALESCE(?, source_app_name),
                    source_bundle_id = COALESCE(?, source_bundle_id)
                WHERE id = ?;
                """
            let stmt = try prepare(sql)
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, now)
            bindOptionalText(stmt, index: 2, value: draft.sourceAppName)
            bindOptionalText(stmt, index: 3, value: draft.sourceBundleId)
            sqlite3_bind_int64(stmt, 4, existing.id)
            try stepDone(stmt)
            let updated = try fetchItem(id: existing.id) ?? existing
            return (updated, false)
        }

        let filePathsJSON = encodePaths(draft.filePaths)
        let sql = """
            INSERT INTO clip_items (
                type, content_hash, plain_text, rtf_data, html_data,
                file_paths_json, blob_path, thumb_path, image_width, image_height,
                byte_size, ocr_text, source_app_name, source_bundle_id,
                is_pinned, is_favorite, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, '', ?, ?, 0, 0, ?, ?);
            """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: draft.type.rawValue)
        bindText(stmt, index: 2, value: draft.contentHash)
        bindText(stmt, index: 3, value: draft.plainText)
        bindOptionalBlob(stmt, index: 4, value: draft.rtfData)
        bindOptionalBlob(stmt, index: 5, value: draft.htmlData)
        bindText(stmt, index: 6, value: filePathsJSON)
        bindOptionalText(stmt, index: 7, value: draft.blobPath)
        bindOptionalText(stmt, index: 8, value: draft.thumbPath)
        sqlite3_bind_int(stmt, 9, Int32(draft.imageWidth))
        sqlite3_bind_int(stmt, 10, Int32(draft.imageHeight))
        sqlite3_bind_int(stmt, 11, Int32(draft.byteSize))
        bindOptionalText(stmt, index: 12, value: draft.sourceAppName)
        bindOptionalText(stmt, index: 13, value: draft.sourceBundleId)
        sqlite3_bind_double(stmt, 14, now)
        sqlite3_bind_double(stmt, 15, now)

        try stepDone(stmt)
        let newId = sqlite3_last_insert_rowid(db)
        guard let inserted = try fetchItem(id: newId) else {
            throw SQLiteStoreError.executeFailed("Failed to read back inserted item")
        }
        return (inserted, true)
    }

    public func fetchItems(
        filter: FilterTab,
        query: String = "",
        limit: Int = 300,
        includeRichData: Bool = false
    ) throws -> [ClipItem] {
        lock.lock()
        defer { lock.unlock() }

        var clauses: [String] = []
        var bindStrings: [String] = []

        switch filter {
        case .all:
            break
        case .text:
            clauses.append("type = 'text'")
        case .image:
            clauses.append("type = 'image'")
        case .file:
            clauses.append("type = 'file'")
        case .favorite:
            clauses.append("(is_favorite = 1 OR is_pinned = 1)")
        }

        let tokens = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map { String($0) }

        for token in tokens {
            let escaped = escapeLike(token)
            let pattern = "%\(escaped)%"
            clauses.append("""
                (
                    plain_text LIKE ? ESCAPE '\\' OR
                    ocr_text LIKE ? ESCAPE '\\' OR
                    file_paths_json LIKE ? ESCAPE '\\' OR
                    COALESCE(source_app_name, '') LIKE ? ESCAPE '\\'
                )
                """)
            bindStrings.append(contentsOf: [pattern, pattern, pattern, pattern])
        }

        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let richCols = includeRichData ? "rtf_data, html_data" : "NULL, NULL"
        let sql = """
            SELECT id, type, content_hash, plain_text, \(richCols),
                   file_paths_json, blob_path, thumb_path, image_width, image_height,
                   byte_size, ocr_text, source_app_name, source_bundle_id,
                   is_pinned, is_favorite, created_at, updated_at,
                   (rtf_data IS NOT NULL OR html_data IS NOT NULL) AS has_rich
            FROM clip_items
            \(whereSQL)
            ORDER BY is_pinned DESC, updated_at DESC
            LIMIT ?;
            """

        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }

        for (idx, str) in bindStrings.enumerated() {
            bindText(stmt, index: Int32(idx + 1), value: str)
        }
        sqlite3_bind_int(stmt, Int32(bindStrings.count + 1), Int32(limit))

        var items: [ClipItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let item = readRow(stmt, hasRichFlagColumn: true) {
                items.append(item)
            }
        }
        return items
    }

    public func fetchRichPayload(id: Int64) throws -> (rtfData: Data?, htmlData: Data?) {
        lock.lock()
        defer { lock.unlock() }

        let stmt = try prepare("SELECT rtf_data, html_data FROM clip_items WHERE id = ? LIMIT 1;")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return (
                columnOptionalBlob(stmt, index: 0),
                columnOptionalBlob(stmt, index: 1)
            )
        }
        return (nil, nil)
    }

    public func releaseMemory() {
        lock.lock()
        defer { lock.unlock() }
        if let db {
            sqlite3_db_release_memory(db)
        }
    }

    public func countItems(filter: FilterTab = .all) throws -> Int {
        lock.lock()
        defer { lock.unlock() }

        let whereClause: String
        switch filter {
        case .all: whereClause = ""
        case .text: whereClause = "WHERE type = 'text'"
        case .image: whereClause = "WHERE type = 'image'"
        case .file: whereClause = "WHERE type = 'file'"
        case .favorite: whereClause = "WHERE is_favorite = 1 OR is_pinned = 1"
        }

        let stmt = try prepare("SELECT COUNT(*) FROM clip_items \(whereClause);")
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return Int(sqlite3_column_int64(stmt, 0))
        }
        return 0
    }

    public func fetchItem(id: Int64) throws -> ClipItem? {
        lock.lock()
        defer { lock.unlock() }

        let sql = """
            SELECT id, type, content_hash, plain_text, rtf_data, html_data,
                   file_paths_json, blob_path, thumb_path, image_width, image_height,
                   byte_size, ocr_text, source_app_name, source_bundle_id,
                   is_pinned, is_favorite, created_at, updated_at
            FROM clip_items
            WHERE id = ?
            LIMIT 1;
            """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return readRow(stmt)
        }
        return nil
    }

    public func fetchItem(byHash hash: String) throws -> ClipItem? {
        lock.lock()
        defer { lock.unlock() }

        let sql = """
            SELECT id, type, content_hash, plain_text, rtf_data, html_data,
                   file_paths_json, blob_path, thumb_path, image_width, image_height,
                   byte_size, ocr_text, source_app_name, source_bundle_id,
                   is_pinned, is_favorite, created_at, updated_at
            FROM clip_items
            WHERE content_hash = ?
            LIMIT 1;
            """
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: hash)
        if sqlite3_step(stmt) == SQLITE_ROW {
            return readRow(stmt)
        }
        return nil
    }

    public func touchItem(id: Int64, timestamp: Date = Date()) throws {
        lock.lock()
        defer { lock.unlock() }

        let stmt = try prepare("UPDATE clip_items SET updated_at = ? WHERE id = ?;")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, timestamp.timeIntervalSince1970)
        sqlite3_bind_int64(stmt, 2, id)
        try stepDone(stmt)
    }

    public func setFavorite(id: Int64, isFavorite: Bool) throws {
        lock.lock()
        defer { lock.unlock() }

        let stmt = try prepare("UPDATE clip_items SET is_favorite = ? WHERE id = ?;")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, isFavorite ? 1 : 0)
        sqlite3_bind_int64(stmt, 2, id)
        try stepDone(stmt)
    }

    public func setPinned(id: Int64, isPinned: Bool) throws {
        lock.lock()
        defer { lock.unlock() }

        let stmt = try prepare("UPDATE clip_items SET is_pinned = ? WHERE id = ?;")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, isPinned ? 1 : 0)
        sqlite3_bind_int64(stmt, 2, id)
        try stepDone(stmt)
    }

    public func updateOCRText(id: Int64, ocrText: String) throws {
        lock.lock()
        defer { lock.unlock() }

        let stmt = try prepare("UPDATE clip_items SET ocr_text = ? WHERE id = ?;")
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: ocrText)
        sqlite3_bind_int64(stmt, 2, id)
        try stepDone(stmt)
    }

    public func updatePlainText(id: Int64, newText: String, timestamp: Date = Date()) throws {
        lock.lock()
        defer { lock.unlock() }

        let newHash = ContentAnalyzer.sha256Hex("text:\(newText)")
        let stmt = try prepare("""
            UPDATE clip_items
            SET plain_text = ?, content_hash = ?, rtf_data = NULL, html_data = NULL,
                byte_size = ?, updated_at = ?
            WHERE id = ?;
            """)
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: newText)
        bindText(stmt, index: 2, value: newHash)
        sqlite3_bind_int(stmt, 3, Int32(newText.utf8.count))
        sqlite3_bind_double(stmt, 4, timestamp.timeIntervalSince1970)
        sqlite3_bind_int64(stmt, 5, id)
        try stepDone(stmt)
    }

    @discardableResult
    public func deleteItem(id: Int64) throws -> RemovedBlobPaths? {
        lock.lock()
        defer { lock.unlock() }

        let item = try fetchItem(id: id)
        let stmt = try prepare("DELETE FROM clip_items WHERE id = ?;")
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        try stepDone(stmt)
        if let item, item.blobPath != nil || item.thumbPath != nil {
            return RemovedBlobPaths(blobPath: item.blobPath, thumbPath: item.thumbPath)
        }
        return nil
    }

    @discardableResult
    public func clearUnfavorited() throws -> [RemovedBlobPaths] {
        lock.lock()
        defer { lock.unlock() }

        let blobs = try queryBlobs("SELECT blob_path, thumb_path FROM clip_items WHERE is_favorite = 0 AND is_pinned = 0;")
        try execute("DELETE FROM clip_items WHERE is_favorite = 0 AND is_pinned = 0;")
        return blobs
    }

    @discardableResult
    public func clearAll() throws -> [RemovedBlobPaths] {
        lock.lock()
        defer { lock.unlock() }

        let blobs = try queryBlobs("SELECT blob_path, thumb_path FROM clip_items;")
        try execute("DELETE FROM clip_items;")
        return blobs
    }

    /// Prunes non-favorited & non-pinned items exceeding maxHistoryCount or older than retentionDays.
    @discardableResult
    public func pruneIfNeeded(maxCount: Int, retentionDays: Int, now: Date = Date()) throws -> [RemovedBlobPaths] {
        lock.lock()
        defer { lock.unlock() }

        var removed: [RemovedBlobPaths] = []

        if retentionDays > 0 {
            let cutoff = now.timeIntervalSince1970 - Double(retentionDays) * 86400.0
            let selectStmt = try prepare("""
                SELECT blob_path, thumb_path FROM clip_items
                WHERE is_favorite = 0 AND is_pinned = 0 AND updated_at < ?;
                """)
            defer { sqlite3_finalize(selectStmt) }
            sqlite3_bind_double(selectStmt, 1, cutoff)
            while sqlite3_step(selectStmt) == SQLITE_ROW {
                removed.append(readBlobPair(selectStmt))
            }

            let deleteStmt = try prepare("""
                DELETE FROM clip_items
                WHERE is_favorite = 0 AND is_pinned = 0 AND updated_at < ?;
                """)
            defer { sqlite3_finalize(deleteStmt) }
            sqlite3_bind_double(deleteStmt, 1, cutoff)
            try stepDone(deleteStmt)
        }

        if maxCount > 0 {
            let selectOverflow = try prepare("""
                SELECT id, blob_path, thumb_path FROM clip_items
                WHERE is_favorite = 0 AND is_pinned = 0
                ORDER BY updated_at DESC
                LIMIT -1 OFFSET ?;
                """)
            defer { sqlite3_finalize(selectOverflow) }
            sqlite3_bind_int(selectOverflow, 1, Int32(maxCount))

            var idsToDelete: [Int64] = []
            while sqlite3_step(selectOverflow) == SQLITE_ROW {
                idsToDelete.append(sqlite3_column_int64(selectOverflow, 0))
                let blob = columnOptionalText(selectOverflow, index: 1)
                let thumb = columnOptionalText(selectOverflow, index: 2)
                if blob != nil || thumb != nil {
                    removed.append(RemovedBlobPaths(blobPath: blob, thumbPath: thumb))
                }
            }

            if !idsToDelete.isEmpty {
                let idList = idsToDelete.map(String.init).joined(separator: ",")
                try execute("DELETE FROM clip_items WHERE id IN (\(idList));")
            }
        }

        return removed
    }

    public func databaseFileSizeBytes() -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: dbURL.path)
        return (attrs?[.size] as? Int64) ?? 0
    }

    // MARK: - Helpers

    private func queryBlobs(_ sql: String) throws -> [RemovedBlobPaths] {
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        var result: [RemovedBlobPaths] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let pair = readBlobPair(stmt)
            if pair.blobPath != nil || pair.thumbPath != nil {
                result.append(pair)
            }
        }
        return result
    }

    private func readBlobPair(_ stmt: OpaquePointer?) -> RemovedBlobPaths {
        RemovedBlobPaths(
            blobPath: columnOptionalText(stmt, index: 0),
            thumbPath: columnOptionalText(stmt, index: 1)
        )
    }

    private func readRow(_ stmt: OpaquePointer?, hasRichFlagColumn: Bool = false) -> ClipItem? {
        guard let stmt else { return nil }
        let id = sqlite3_column_int64(stmt, 0)
        let typeRaw = columnText(stmt, index: 1)
        guard let type = ClipType(rawValue: typeRaw) else { return nil }
        let hash = columnText(stmt, index: 2)
        let plainText = columnText(stmt, index: 3)
        let rtfData = columnOptionalBlob(stmt, index: 4)
        let htmlData = columnOptionalBlob(stmt, index: 5)
        let filePathsJSON = columnText(stmt, index: 6)
        let blobPath = columnOptionalText(stmt, index: 7)
        let thumbPath = columnOptionalText(stmt, index: 8)
        let imageWidth = Int(sqlite3_column_int(stmt, 9))
        let imageHeight = Int(sqlite3_column_int(stmt, 10))
        let byteSize = Int(sqlite3_column_int(stmt, 11))
        let ocrText = columnText(stmt, index: 12)
        let sourceAppName = columnOptionalText(stmt, index: 13)
        let sourceBundleId = columnOptionalText(stmt, index: 14)
        let isPinned = sqlite3_column_int(stmt, 15) != 0
        let isFavorite = sqlite3_column_int(stmt, 16) != 0
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 17))
        let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 18))
        let hasRich = hasRichFlagColumn
            ? (sqlite3_column_int(stmt, 19) != 0)
            : (rtfData != nil || htmlData != nil)

        return ClipItem(
            id: id,
            type: type,
            contentHash: hash,
            plainText: plainText,
            rtfData: rtfData,
            htmlData: htmlData,
            hasRichFormatting: hasRich,
            filePaths: decodePaths(filePathsJSON),
            blobPath: blobPath,
            thumbPath: thumbPath,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            byteSize: byteSize,
            ocrText: ocrText,
            sourceAppName: sourceAppName,
            sourceBundleId: sourceBundleId,
            isPinned: isPinned,
            isFavorite: isFavorite,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    private func execute(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? currentErrorMessage()
            sqlite3_free(errMsg)
            throw SQLiteStoreError.executeFailed("\(msg) | SQL: \(sql)")
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer? {
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
            throw SQLiteStoreError.prepareFailed("\(currentErrorMessage()) | SQL: \(sql)")
        }
        return stmt
    }

    private func stepDone(_ stmt: OpaquePointer?) throws {
        let rc = sqlite3_step(stmt)
        if rc != SQLITE_DONE && rc != SQLITE_ROW {
            throw SQLiteStoreError.executeFailed(currentErrorMessage())
        }
    }

    private func currentErrorMessage() -> String {
        guard let db else { return "Database closed" }
        return String(cString: sqlite3_errmsg(db))
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, index: Int32, value: String?) {
        if let value {
            bindText(stmt, index: index, value: value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalBlob(_ stmt: OpaquePointer?, index: Int32, value: Data?) {
        guard let value else {
            sqlite3_bind_null(stmt, index)
            return
        }
        _ = value.withUnsafeBytes { ptr in
            sqlite3_bind_blob(stmt, index, ptr.baseAddress, Int32(value.count), SQLITE_TRANSIENT_DESTRUCTOR)
        }
    }

    private func columnText(_ stmt: OpaquePointer?, index: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: ptr)
    }

    private func columnOptionalText(_ stmt: OpaquePointer?, index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: ptr)
    }

    private func columnOptionalBlob(_ stmt: OpaquePointer?, index: Int32) -> Data? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let bytes = sqlite3_column_blob(stmt, index) else {
            return nil
        }
        let count = Int(sqlite3_column_bytes(stmt, index))
        return Data(bytes: bytes, count: count)
    }

    private func encodePaths(_ paths: [String]) -> String {
        guard !paths.isEmpty,
              let data = try? JSONEncoder().encode(paths),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }

    private func decodePaths(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let paths = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return paths
    }

    private func escapeLike(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
