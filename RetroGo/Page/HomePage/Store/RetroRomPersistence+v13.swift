//
//  RetroRomPersistence+v13.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/12.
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

import SQLite

extension RetroRomPersistence {
    // The v1 and v2 schema builders still need the original column.
    static let preferIcon = SQLite.Expression<String?>("prefer_icon")

    static func databaseV13(db: Connection) throws {
        try databaseV12(db: db)
        try migrationV12ToV13(db: db)
    }

    static func migrationV12ToV13(db: Connection) throws {
        try db.transaction {
            guard let version = try db.scalar("PRAGMA user_version") as? Int64, version <= 13 else { return }

            // Both views explicitly aliased the old column. RENAME alone leaves those aliases intact.
            try db.run("DROP VIEW IF EXISTS romtaginfoview")
            try db.run("DROP VIEW IF EXISTS folderchildreninfoview")
            for (table, column) in [("romfolder", "display_config"), ("romgame", "cover_info")] {
                let columns = try db.prepare("PRAGMA table_info(\(table))").map { $0[1] as? String }
                guard !columns.contains(column) else { continue }
                if columns.contains("prefer_icon") {
                    try db.run("ALTER TABLE \(table) RENAME COLUMN prefer_icon TO \(column)")
                } else {
                    try db.run("ALTER TABLE \(table) ADD COLUMN \(column) TEXT")
                }
            }
            try db.run("""
                CREATE VIEW IF NOT EXISTS romtaginfoview AS
                    SELECT
                        romgame.key AS key,
                        entry.raw_name AS raw_name,
                        romgame.show_name AS show_name,
                        romgame.parent AS parent,
                        romgame.create_at AS create_at,
                        romgame.update_at AS update_at,
                        (
                            SELECT COALESCE(SUM(file.file_size), 0)
                            FROM romgamefile AS file
                            WHERE file.key = romgame.key
                        ) AS file_size,
                        romgame.sha256 AS sha256,
                        romgame.crc32 AS crc32,
                        romgame.last_play_at AS last_play_at,
                        romgame.play_time AS play_time,
                        romgame.prefer_core AS prefer_core,
                        romgame.cover_info AS cover_info,
                        romgame.file_group_type AS file_group_type,
                        (
                            SELECT GROUP_CONCAT(tag.id)
                            FROM romgametag AS tag
                            WHERE tag.key = romgame.key
                        ) AS tag_ids_text
                    FROM romgame
                    LEFT JOIN romgamefile AS entry
                        ON entry.key = romgame.key
                       AND entry.raw_name = romgame.entry_file_key;
                """)
            try createFolderChildrenView(db: db, localOnly: false)
            try db.run("PRAGMA user_version = 13")
        }
    }

    static func createFolderChildrenView(db: Connection, localOnly: Bool) throws {
        let games = localOnly ? "localromgame" : "romgame"
        try db.run("""
                CREATE VIEW IF NOT EXISTS folderchildreninfoview AS
                    SELECT
                        romfolder.key AS key,
                        romfolder.raw_name AS raw_name,
                        romfolder.show_name AS show_name,
                        romfolder.parent AS parent,
                        romfolder.create_at AS create_at,
                        romfolder.update_at AS update_at,
                        romfolder.prefer_core AS prefer_core,
                        romfolder.display_config AS display_config,
                        (
                            SELECT GROUP_CONCAT(child_folder.key, '|')
                            FROM romfolder AS child_folder
                            WHERE child_folder.parent = romfolder.key
                              AND child_folder.key != 'root'
                        ) AS folder_children,
                        (
                            SELECT GROUP_CONCAT(child_game.key, '|')
                            FROM \(games) AS child_game
                            WHERE child_game.parent = romfolder.key
                        ) AS file_children
                FROM romfolder;
                """)
    }
}
