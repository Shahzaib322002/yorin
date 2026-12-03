import Foundation
import GRDB
import MangaData

// Runs each iOS migration on an empty in-memory database with statement tracing on, and writes the statements
// it executed (GRDB's own bookkeeping left out) to `<out>/<NNN>_<identifier>.sql`.
let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "migrations", isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for file in try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil)
where file.pathExtension == "sql" || file.lastPathComponent == "schema.snapshot" {
    try FileManager.default.removeItem(at: file)
}

final class Capture: @unchecked Sendable {
    var statements: [String] = []
}

let capture = Capture()
var config = Configuration()
config.prepareDatabase { db in
    db.trace(options: .statement) { event in
        if case let .statement(statement) = event { capture.statements.append(statement.sql) }
    }
}
let queue = try DatabaseQueue(configuration: config)
let migrator = Schema.migrator()

func isBookkeeping(_ sql: String) -> Bool {
    let upper = sql.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    for prefix in ["BEGIN", "COMMIT", "ROLLBACK", "SAVEPOINT", "RELEASE", "PRAGMA", "SELECT"]
    where upper.hasPrefix(prefix) {
        return true
    }
    return upper.contains("GRDB_MIGRATIONS")
}

for (index, id) in migrator.migrations.enumerated() {
    capture.statements.removeAll()
    try migrator.migrate(queue, upTo: id)
    let statements = capture.statements.filter { !isBookkeeping($0) }.map { sql -> String in
        let trimmed = sql.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix(";") ? trimmed : trimmed + ";"
    }
    let header = "-- GRDB migration \"\(id)\", exported from apps/ios MangaData by tools/export-schema. Do not edit.\n\n"
    let body = header + statements.joined(separator: "\n\n") + "\n"
    let name = String(format: "%03d_%@.sql", index + 1, id)
    try body.write(to: out.appendingPathComponent(name), atomically: true, encoding: .utf8)
    print(name, statements.count, "statements")
}

// The resulting schema as SQLite stores it, so the Rust tests can prove the desktop database ends up identical.
let snapshot = try queue.read { db in
    try Row.fetchAll(db, sql: """
    SELECT type, name, tbl_name, sql FROM sqlite_master
    WHERE name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations' ORDER BY type, name
    """).map { row -> String in
        let sql: String? = row["sql"]
        return "\(row["type"] as String) \(row["name"] as String) ON \(row["tbl_name"] as String)\n\(sql ?? "-")\n"
    }
}
try (snapshot.joined(separator: "\n")).write(
    to: out.appendingPathComponent("schema.snapshot"), atomically: true, encoding: .utf8
)
print("schema.snapshot", snapshot.count, "objects")
