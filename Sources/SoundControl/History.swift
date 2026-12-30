import Foundation
import SQLite3

struct SoundPoint: Equatable, Sendable {
    let second: Int
    let db: Double
    let muted: Bool
}

struct SoundTrack: Identifiable, Sendable {
    let id: String
    let name: String
    var last: Int
    var points: [Int: SoundPoint] = [:]
}

struct TimeRange: Equatable, Sendable {
    static let day = 86_400
    let start: Int
    let end: Int // exclusive
    var width: Int { end - start }
    var step: Int { (width + 599) / 600 }
    var count: Int { (width + step - 1) / step }

    init(now: Int, duration: Int, ending: Int? = nil) {
        let span = min(Self.day, max(15, duration))
        end = min(now + 1, max(now + 1 - Self.day + span, ending ?? now + 1))
        start = end - span
    }
}

// One stable rank per burst. Updating a peak never moves an already playing app.
struct Activity {
    private(set) var last: [String: Double] = [:]
    private(set) var started: [String: Double] = [:]

    mutating func restore(_ times: [String: Double]) {
        last.merge(times, uniquingKeysWith: max)
    }

    mutating func expire(before cutoff: Double) -> Bool {
        let count = last.count
        last = last.filter { $0.value > cutoff }
        return count != last.count
    }

    mutating func update(_ ids: Set<String>, at now: Double) {
        started = started.filter { now - (last[$0.key] ?? 0) <= 2 }
        for id in ids {
            if started[id] == nil { started[id] = now }
            last[id] = now
        }
    }

    func sorted(_ sources: [Source]) -> [Source] {
        sources.sorted { a, b in
            let x = started[a.id], y = started[b.id]
            if (x != nil) != (y != nil) { return x != nil }
            let left = x ?? last[a.id] ?? 0
            let right = y ?? last[b.id] ?? 0
            if left != right { return left > right }
            let compare = a.name.localizedStandardCompare(b.name)
            return compare == .orderedSame ? a.id < b.id : compare == .orderedAscending
        }
    }
}

struct Sample: Sendable {
    let id: String
    let name: String
    let point: SoundPoint

    init?(source: Source, amplitude: Float, time: Double, muted: Bool) {
        guard amplitude.isFinite, amplitude > 0.001 else { return nil }
        id = source.id
        name = source.name
        point = SoundPoint(second: Int(time), db: min(0, 20 * log10(Double(amplitude))), muted: muted)
    }
}

// Keep storage and chart queries off the audio callback and the main thread.
actor HistoryStore {
    private let url: URL
    private var connection: Database?
    private var nextCleanup = 0

    init(url: URL = URL.applicationSupportDirectory
        .appending(path: "Application Sound Control/Levels.sqlite")) {
        self.url = url
    }

    private func database() throws -> Database {
        if let connection { return connection }
        let db = try Database(url)
        connection = db
        return db
    }

    func save(_ samples: [Sample], now: Int) throws {
        guard !samples.isEmpty || now >= nextCleanup else { return }
        let db = try database()
        if now >= nextCleanup {
            try db.run("DELETE FROM levels WHERE t <= \(now - TimeRange.day)")
            nextCleanup = now + 60
        }
        guard !samples.isEmpty else { return }
        try db.run("BEGIN")
        do {
            for sample in samples {
                try db.statement("""
                    INSERT INTO levels(t, app, name, db, muted) VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(t, app, muted) DO UPDATE SET db = max(db, excluded.db)
                    """) { stmt in
                    let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                    sqlite3_bind_int64(stmt, 1, Int64(sample.point.second))
                    sqlite3_bind_text(stmt, 2, sample.id, -1, copy)
                    sqlite3_bind_text(stmt, 3, sample.name, -1, copy)
                    sqlite3_bind_double(stmt, 4, sample.point.db)
                    sqlite3_bind_int(stmt, 5, sample.point.muted ? 1 : 0)
                    guard sqlite3_step(stmt) == SQLITE_DONE else { throw db.error }
                }
            }
            try db.run("COMMIT")
        } catch {
            try? db.run("ROLLBACK")
            throw error
        }
    }

    func recent(now: Int) throws -> [String: Double] {
        var times: [String: Double] = [:]
        try database().rows("SELECT app, max(t) FROM levels WHERE t > \(now - TimeRange.day) AND t <= \(now) GROUP BY app") {
            times[String(cString: sqlite3_column_text($0, 0))] = sqlite3_column_double($0, 1)
        }
        return times
    }

    func tracks(_ range: TimeRange, includeMuted: Bool) throws -> [SoundTrack] {
        var tracks: [String: SoundTrack] = [:]
        // SQLite returns the other columns from the row containing max(db).
        // Keep the actual time of each peak even at the widest zoom.
        try database().rows("""
            SELECT app, name, t, max(db), muted, (t - \(range.start)) / \(range.step) AS bucket
            FROM levels WHERE t >= \(range.start) AND t < \(range.end) \(includeMuted ? "" : "AND muted = 0")
            GROUP BY app, bucket
            """) { stmt in
            let id = String(cString: sqlite3_column_text(stmt, 0))
            let second = Int(sqlite3_column_int64(stmt, 2))
            if tracks[id] == nil {
                tracks[id] = SoundTrack(id: id, name: String(cString: sqlite3_column_text(stmt, 1)), last: second)
            }
            let bucket = Int(sqlite3_column_int(stmt, 5))
            tracks[id]?.points[bucket] = SoundPoint(second: second, db: sqlite3_column_double(stmt, 3),
                                                   muted: sqlite3_column_int(stmt, 4) != 0)
            if second > (tracks[id]?.last ?? 0) { tracks[id]?.last = second }
        }
        return tracks.values.sorted { $0.last == $1.last ? $0.id < $1.id : $0.last > $1.last }
    }

    func clear() throws { try database().run("DELETE FROM levels") }
}

private final class Database {
    private let db: OpaquePointer
    var error: NSError {
        NSError(domain: "LevelHistory", code: Int(sqlite3_errcode(db)),
                userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }

    init(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw CocoaError(.fileWriteUnknown)
        }
        db = handle
        try run("PRAGMA journal_mode=WAL")
        try run("PRAGMA synchronous=NORMAL")
        try run("""
            CREATE TABLE IF NOT EXISTS levels(
                t INTEGER, app TEXT, name TEXT, db REAL, muted INTEGER,
                PRIMARY KEY(t, app, muted)
            ) WITHOUT ROWID
            """)
    }

    deinit { sqlite3_close(db) }

    func run(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error }
    }

    func statement(_ sql: String, _ body: (OpaquePointer) throws -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error }
        defer { sqlite3_finalize(stmt) }
        try body(stmt)
    }

    func rows(_ sql: String, _ body: (OpaquePointer) -> Void) throws {
        try statement(sql) { stmt in
            while true {
                switch sqlite3_step(stmt) {
                case SQLITE_ROW: body(stmt)
                case SQLITE_DONE: return
                default: throw error
                }
            }
        }
    }
}
