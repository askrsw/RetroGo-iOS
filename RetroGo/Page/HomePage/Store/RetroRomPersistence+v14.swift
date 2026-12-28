//
//  RetroRomPersistence+v14.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/26.
//  Copyright © 2026 haharsw. All rights reserved.
//
//  ---------------------------------------------------------------------------------
//  This file is part of RetroGo.
//  ---------------------------------------------------------------------------------
//
//  RetroGo is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  RetroGo is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <https://www.gnu.org/licenses/>.
//

import Foundation
import ObjcHelper
import SQLite

enum RemoteGameCacheBadgeState: Equatable, Sendable {
    case none
    case pinned
    case cached
    case uncached
}

extension RetroRomPersistence {
    static let remoteOnly = SQLite.Expression<Bool>("remote_only")
    static let localGameView = SQLite.View("localromgame")
    static let allGameInfoView = SQLite.View("allromgameinfo")

    static var hasRemoteGames: Bool {
        (try? sqlite.scalar("SELECT 1 FROM romgame WHERE remote_only=1 OR remote_copy IS NOT NULL LIMIT 1") as? Int64) == 1
    }

    static var remoteCachedGameCount: Int {
        Int((try? sqlite.scalar("SELECT COUNT(*) FROM remote_cache") as? Int64) ?? 0)
    }

    /// Batch-queries local `remote_cache` rows for the given remote-only ROM keys.
    /// Zero network I/O; keys absent from `remote_cache` resolve to `.uncached`.
    static func remoteCacheStates(for keys: [String]) -> [String: RemoteGameCacheBadgeState] {
        guard !keys.isEmpty else { return [:] }
        var states = Dictionary(uniqueKeysWithValues: keys.map { ($0, RemoteGameCacheBadgeState.uncached) })
        let chunkSize = 500
        var offset = 0
        while offset < keys.count {
            let end = min(offset + chunkSize, keys.count)
            let slice = Array(keys[offset..<end])
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            let sql = "SELECT rom_key, retained FROM remote_cache WHERE rom_key IN (\(placeholders))"
            let bindings: [Binding?] = slice
            if let rows = try? sqlite.prepare(sql, bindings) {
                for row in rows {
                    if let key = row[0] as? String, let retained = row[1] as? Int64 {
                        states[key] = (retained == 1) ? .pinned : .cached
                    }
                }
            }
            offset = end
        }
        return states
    }

    // Non-null only while a remote identity also owns a Library location.
    static let remoteCopy = SQLite.Expression<String?>("remote_copy")

    static func migrationV13ToV14(db: Connection) throws {
        try db.transaction(.immediate) {
            guard try db.scalar("PRAGMA user_version") as? Int64 == 13 else { return }
            // Keep all existing foreign keys. The root satisfies the legacy NOT NULL
            // parent constraint but never confers local membership on remote games.
            try db.execute("""
                ALTER TABLE romgame ADD COLUMN remote_only INTEGER NOT NULL DEFAULT 0
                    CHECK(remote_only IN (0,1) AND (remote_only = 0 OR parent = 'root'));
                ALTER TABLE romgame ADD COLUMN remote_copy TEXT CHECK(remote_copy IS NULL OR remote_only = 0);
                CREATE INDEX romgame_content ON romgame(sha256);
                CREATE INDEX romgame_key_folded ON romgame(key COLLATE NOCASE);
                CREATE INDEX romfolder_key_folded ON romfolder(key COLLATE NOCASE);
                CREATE VIEW localromgame AS SELECT * FROM romgame WHERE remote_only = 0;
                CREATE VIEW allromgameinfo AS
                    SELECT info.*, g.remote_only, g.remote_copy FROM romtaginfoview info JOIN romgame g USING(key);
                CREATE VIEW localromtaginfo AS SELECT * FROM allromgameinfo WHERE remote_only = 0;
                DROP VIEW folderchildreninfoview;

                CREATE TABLE remote_source (
                    server_id TEXT NOT NULL,
                    share TEXT NOT NULL,
                    entry_path TEXT NOT NULL,
                    rom_key TEXT NOT NULL REFERENCES romgame(key) ON DELETE RESTRICT,
                    entry_bytes INTEGER,
                    modified REAL,
                    last_verified REAL NOT NULL DEFAULT 0,
                    PRIMARY KEY(server_id, share, entry_path)
                ) WITHOUT ROWID;
                CREATE INDEX remote_source_game ON remote_source(rom_key);

                CREATE TABLE remote_cache (
                    rom_key TEXT PRIMARY KEY REFERENCES romgame(key) ON DELETE RESTRICT,
                    generation TEXT NOT NULL UNIQUE,
                    retained INTEGER NOT NULL CHECK(retained IN (0,1)),
                    byte_count INTEGER NOT NULL CHECK(byte_count >= 0),
                    last_used REAL NOT NULL,
                    dependencies TEXT NOT NULL DEFAULT '{}'
                ) WITHOUT ROWID;
                CREATE INDEX remote_cache_lru ON remote_cache(retained, last_used);

                -- Cleanup survives removal of the owning romgame row and an app restart.
                CREATE TABLE remote_pending_cleanup (
                    rom_key TEXT PRIMARY KEY COLLATE NOCASE,
                    manifest TEXT NOT NULL
                ) WITHOUT ROWID;
                CREATE INDEX remote_cache_recent ON remote_cache(last_used DESC, rom_key DESC);
                """)
            try createFolderChildrenView(db: db, localOnly: true)
            // SQLite defers resolving view dependencies until the first query.
            _ = try db.prepare("SELECT remote_only, remote_copy FROM localromtaginfo LIMIT 0")
            _ = try db.prepare("SELECT * FROM folderchildreninfoview LIMIT 0")
            try db.run("PRAGMA user_version = 14")
        }
    }

    // A single connection owns all importers. Reserve before copying any files.
    // An abandoned batch only consumes a candidate until this connection closes.
    static func reserveKey(db: Connection,
                           generate: () -> String = { NSString.randomString(AppConfig.shared.romBusinessKeyLength, caseInsensitive: false) },
                           available: (String) -> Bool) throws -> String {
        try db.run("CREATE TEMP TABLE IF NOT EXISTS reserved_rom_keys (key TEXT PRIMARY KEY COLLATE NOCASE)")
        while true {
            let key = generate()
            guard available(key) else { continue }
            var reserved = false
            try db.savepoint {
                try db.run("""
                    INSERT OR IGNORE INTO reserved_rom_keys(key)
                    SELECT ? WHERE NOT EXISTS (SELECT 1 FROM romgame WHERE key = ? COLLATE NOCASE)
                    AND NOT EXISTS (SELECT 1 FROM romfolder WHERE key = ? COLLATE NOCASE)
                    AND NOT EXISTS (SELECT 1 FROM remote_pending_cleanup WHERE rom_key = ?)
                    """, key, key, key, key)
                reserved = db.changes == 1
            }
            if reserved { return key }
        }
    }
}

struct RemoteGameSource: Hashable, Sendable {
    let server: UUID
    let share: String
    let path: String

    var folder: String { (path as NSString).deletingLastPathComponent }
    var filename: String { (path as NSString).lastPathComponent }

    static func locations(for key: String, in db: Connection) throws -> [Self] {
        try db.prepare("""
            SELECT server_id, share, entry_path FROM remote_source
            WHERE rom_key = ? ORDER BY last_verified DESC, server_id, share, entry_path
            """, key).compactMap { row in
                guard let id = row[0] as? String, let server = UUID(uuidString: id),
                      let share = row[1] as? String, RemoteFileItem.valid(share),
                      let path = row[2] as? String, path.components(separatedBy: "/").allSatisfy(RemoteFileItem.valid)
                else { return nil }
                return Self(server: server, share: share, path: path)
            }
    }

    func record(_ item: RemoteFileItem?, in db: Connection) throws {
        try db.run("""
            UPDATE remote_source SET entry_bytes = ?, modified = ?, last_verified = ?
            WHERE server_id = ? AND share = ? AND entry_path = ?
            """, item?.size, item?.modified?.timeIntervalSince1970, Date().timeIntervalSince1970,
            server.uuidString, share, path)
    }

    func changed(_ item: RemoteFileItem, in db: Connection) throws -> Bool {
        for row in try db.prepare("""
            SELECT entry_bytes, modified FROM remote_source WHERE server_id = ? AND share = ? AND entry_path = ?
            """, server.uuidString, share, path) {
            return !item.matchesSource(bytes: row[0] as? Int64, timestamp: row[1] as? Double)
        }
        return false
    }

    func key(in db: Connection) throws -> String? {
        try db.scalar("""
            SELECT rom_key FROM remote_source WHERE server_id = ? AND share = ? AND entry_path = ?
            """, server.uuidString, share, path) as? String
    }

    // Called inside the publication transaction. A local duplicate may already
    // own independent settings and saves, so never attach it implicitly.
    func resolve(_ game: RetroRomFileItem, replacing confirmedKey: String?, in db: Connection) throws -> (key: String, entry: String) {
        guard let hash = game.sha256, hash.count == 64 else { throw RemoteTransferError.unsafe }
        let previous = try key(in: db)
        let rows = try db.prepare("""
            SELECT key, entry_file_key, (remote_only OR remote_copy IS NOT NULL), file_group_type FROM romgame WHERE sha256 = ?
            """, hash)
        var matches = [(key: String, entry: String, remote: Bool)]()
        for row in rows {
            guard let key = row[0] as? String, let entry = row[1] as? String,
                  row[3] as? String == game.fileGroupType.rawValue,
                  game.fileGroupType == .single || entry == game.rawName else {
                throw RemoteGameCache.Failure.conflict
            }
            matches.append((key, entry, row[2] as? Int64 == 1))
        }
        let match = matches.first { $0.key == previous } ?? (matches.count == 1 ? matches.first : nil)
        if let previous, previous != match?.key, previous != confirmedKey {
            throw RemoteGameCache.Failure.sourceChanged(previous)
        }
        let identity: (key: String, entry: String)
        if let match, match.remote {
            identity = (match.key, match.entry)
        } else if matches.isEmpty {
            try db.run(game.insert)
            for member in game.subItems { try db.run(member.insert) }
            identity = (game.key, game.rawName)
        } else {
            throw RemoteGameCache.Failure.conflict
        }
        try db.run("""
            INSERT INTO remote_source(server_id,share,entry_path,rom_key) VALUES(?,?,?,?)
            ON CONFLICT(server_id,share,entry_path) DO UPDATE SET rom_key = excluded.rom_key
            """, server.uuidString, share, path, identity.key)
        return identity
    }
}
