//
//  DebugDataLink.swift
//  RetroGo
//
//  Created by haharsw on 2026/4/21.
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
import os

enum DebugDataLink {
    private static func symlinkDestination(at url: URL, fileManager: FileManager) -> String? {
        try? fileManager.destinationOfSymbolicLink(atPath: url.path)
    }

    static func sync() {
        let config = AppConfig.shared
        let links = [
            ("retrogo_app_support_link", URL(fileURLWithPath: config.dataFolder, isDirectory: true)),
            ("retrogo_remote_cache_link", config.remoteCacheFolder),
            ("retrogo_remote_transfer_link", config.remoteTransferFolder)
        ]
        let fm = FileManager.default
        guard let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        for (name, destination) in links {
            let link = documents.appendingPathComponent(name)
            do {
                let target = symlinkDestination(at: link, fileManager: fm)
                #if DEBUG
                try fm.createDirectory(at: destination, withIntermediateDirectories: true)
                if let target {
                    let url = URL(fileURLWithPath: target, relativeTo: documents)
                    if url.standardizedFileURL.path == destination.standardizedFileURL.path { continue }
                    try fm.removeItem(at: link)
                } else if fm.fileExists(atPath: link.path) {
                    // Never replace a user's file or directory in Documents.
                    continue
                }
                try fm.createSymbolicLink(atPath: link.path, withDestinationPath: destination.path)
                #else
                if target != nil { try fm.removeItem(at: link) }
                #endif
            } catch {
                RetroGoLogger.general.error("Failed to sync debug data link: \(String(describing: error))")
            }
        }
    }
}
