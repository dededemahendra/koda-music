import Foundation
import SQLite3

// Thin, honest wrappers over the SQLite C API. GRDB owns the connection, the
// migrator and the transaction scoping; these exist only so the two hot loops
// (scan insert, full library load) can skip GRDB's Codable path, which the
// persistence probe measured at roughly three times the cost of raw sqlite3
// for both insert and fetch at 100k rows.

/// SQLite's "copy this buffer, I may free it" sentinel.
let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum LibraryError: Error, CustomStringConvertible {
    case notOpen
    case sqlite(code: Int32, message: String, sql: String)
    case upsertReturnedNoRow(path: String)
    case createPlaylistReturnedNoRow(name: String)

    public var description: String {
        switch self {
        case .notOpen:
            return "The library database is not open. Call open() first."
        case let .sqlite(code, message, sql):
            return "SQLite error \(code): \(message) — \(sql.prefix(200))"
        case let .upsertReturnedNoRow(path):
            return "The library did not return a row id for \(path)."
        case let .createPlaylistReturnedNoRow(name):
            return "The library did not return a row id when creating playlist \"\(name)\"."
        }
    }
}

/// A prepared statement bound to one connection. Finalised on deallocation, so
/// the statement cache must be emptied before the connection is closed.
final class RawStatement {
    let handle: OpaquePointer
    private let connection: OpaquePointer
    private let sql: String

    init(connection: OpaquePointer, sql: String) throws {
        var handle: OpaquePointer?
        let rc = sqlite3_prepare_v2(connection, sql, -1, &handle, nil)
        guard rc == SQLITE_OK, let handle else {
            let message = String(cString: sqlite3_errmsg(connection))
            sqlite3_finalize(handle)
            throw LibraryError.sqlite(code: rc, message: message, sql: sql)
        }
        self.handle = handle
        self.connection = connection
        self.sql = sql
    }

    deinit { sqlite3_finalize(handle) }

    func reset() {
        sqlite3_reset(handle)
        sqlite3_clear_bindings(handle)
    }

    /// Advances the cursor. Returns true while rows remain.
    @discardableResult
    func step() throws -> Bool {
        let rc = sqlite3_step(handle)
        switch rc {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default:
            throw LibraryError.sqlite(code: rc,
                                      message: String(cString: sqlite3_errmsg(connection)),
                                      sql: sql)
        }
    }

    /// Runs a statement that returns no rows.
    func run() throws {
        while try step() {}
    }

    // MARK: - Binding (1-based, as SQLite counts)

    func bind(_ index: Int32, text: String) {
        sqlite3_bind_text(handle, index, text, -1, sqliteTransient)
    }

    func bind(_ index: Int32, text: String?) {
        if let text { bind(index, text: text) } else { sqlite3_bind_null(handle, index) }
    }

    func bind(_ index: Int32, int: Int64) {
        sqlite3_bind_int64(handle, index, int)
    }

    func bind(_ index: Int32, int: Int?) {
        if let int { sqlite3_bind_int64(handle, index, Int64(int)) }
        else { sqlite3_bind_null(handle, index) }
    }

    func bind(_ index: Int32, double: Double) {
        sqlite3_bind_double(handle, index, double)
    }

    func bind(_ index: Int32, double: Double?) {
        if let double { sqlite3_bind_double(handle, index, double) }
        else { sqlite3_bind_null(handle, index) }
    }

    // MARK: - Reading (0-based, as SQLite counts)

    @inline(__always)
    func text(_ column: Int32) -> String {
        guard let c = sqlite3_column_text(handle, column) else { return "" }
        return String(cString: c)
    }

    @inline(__always)
    func textOrNil(_ column: Int32) -> String? {
        guard let c = sqlite3_column_text(handle, column) else { return nil }
        return String(cString: c)
    }

    @inline(__always)
    func int64(_ column: Int32) -> Int64 { sqlite3_column_int64(handle, column) }

    @inline(__always)
    func int(_ column: Int32) -> Int { Int(sqlite3_column_int64(handle, column)) }

    @inline(__always)
    func intOrNil(_ column: Int32) -> Int? {
        sqlite3_column_type(handle, column) == SQLITE_NULL
            ? nil : Int(sqlite3_column_int64(handle, column))
    }

    @inline(__always)
    func double(_ column: Int32) -> Double { sqlite3_column_double(handle, column) }

    @inline(__always)
    func doubleOrNil(_ column: Int32) -> Double? {
        sqlite3_column_type(handle, column) == SQLITE_NULL
            ? nil : sqlite3_column_double(handle, column)
    }
}
