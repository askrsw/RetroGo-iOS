//
//  RemoteMameDependencies.swift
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
import RACoordinator

/// Only catalog-confirmed games may request sibling archives or set-specific disks.
enum RemoteMameDependencies {
    struct Missing: LocalizedError {
        let name: String
        var errorDescription: String? { String(format: smbText("missing"), name) }
    }

    struct SupportArchive: LocalizedError {
        var errorDescription: String? { smbText("supportArchive") }
    }

    static func prepare(_ batch: RomTransferBatch, source: RemoteGameSource, provider: any RemoteFileProvider,
                        ignoreMameAudit: Bool = false,
                        progress: Progress, update: @escaping RemoteGameDownloads.Update) async throws {
        guard batch.files.count == 1, let file = batch.files.first,
              MameBiosFolder.archiveExtensions.contains(file.pathExtension.lowercased()),
              MameCatalogBuilder.shared.waitUntilReady(),
              let match = MameArchiveIdentifier.identify(archiveAtPath: file.path, fileName: source.filename) else { return }
        guard !match.machine.isSupportSet else { throw SupportArchive() }
        guard let bios = await MainActor.run(body: { RetroRomCoreManager.shared.core(MameImportScreener.mameCoreId)
                  .flatMap { MameBiosFolder(core: $0) } }) else { return }
        batch.detectedCoreID = MameImportScreener.mameCoreId
        guard !ignoreMameAudit else { return }
        let audit = MameSetAuditor.audit(machine: match.machine, format: match.formatName, entries: match.entryKeys,
                                        archiveFileName: source.filename, biosFolder: bios)
        var missing = [String: Set<MameRomKey>]()
        for problem in audit.problems {
            switch problem.source {
            case .game: throw Missing(name: problem.fileName)
            case .bios(let set), .device(let set), .parent(let set):
                missing[set, default: []].insert(problem.key)
            }
        }
        guard !missing.isEmpty || !audit.requiredDisks.isEmpty else { return }
        try Task.checkCancellation()
        let rows = try await provider.entries(share: source.share, path: source.folder)
        let root = batch.content.appendingPathComponent(AppConfig.shared.remoteDependencyFolderName, isDirectory: true)
        let fm = FileManager.default
        func fetch(_ row: RemoteFileItem, folder: String, name: String) async throws -> URL {
            try Task.checkCancellation()
            guard name.components(separatedBy: "/").allSatisfy(RemoteFileItem.valid),
                  !row.directory, row.size > 0 else { throw RemoteTransferError.unsafe }
            let child = try await provider.receive(share: source.share, path: folder, selection: [row],
                                                   includeHidden: true, progress: progress, update: update)
            guard child.files.count == 1, let url = child.files.first,
                  try child.relativePath(of: url) == row.name else { throw SMBFailure.changed }
            let target = root.appendingPathComponent(name)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: url, to: target)
            return target
        }

        for set in missing.keys.sorted() {
            guard RemoteFileItem.valid(set), let required = missing[set] else { throw RemoteTransferError.unsafe }
            for ext in MameBiosFolder.archiveExtensions {
                let name = "\(set).\(ext)"
                guard !fm.fileExists(atPath: bios.filePath(name)),
                      let row = try find(name, in: rows, directory: false), row.name != source.filename else { continue }
                let local = try await fetch(row, folder: source.folder, name: name)
                let entries = try RAArchiveReader.entriesOfArchive(atPath: local.path)
                let keys = Set(entries.filter(\.hasCRC).map { MameRomKey(crc: $0.crc32, size: Int64(clamping: $0.size)) })
                guard !required.isDisjoint(with: keys) else {
                    try fm.removeItem(at: local)
                    continue
                }
                batch.dependencies[name] = row.size
                if required.isSubset(of: keys) { break }
            }
        }

        let set = audit.machine.name
        guard RemoteFileItem.valid(set) else { throw RemoteTransferError.unsafe }
        var diskRows = [RemoteFileItem]()
        var diskFolder = source.folder
        if !audit.requiredDisks.isEmpty, let folder = try find(set, in: rows, directory: true) {
            diskFolder = source.folder.isEmpty ? folder.name : source.folder + "/" + folder.name
            diskRows = try await provider.entries(share: source.share, path: diskFolder)
        }
        for disk in audit.requiredDisks {
            let filename = disk + ".chd"
            guard RemoteFileItem.valid(filename) else { throw RemoteTransferError.unsafe }
            let nested = try find(filename, in: diskRows, directory: false)
            guard let row = try nested ?? find(filename, in: rows, directory: false) else { continue }
            let name = "\(set)/\(filename)"
            let local = try await fetch(row, folder: nested == nil ? source.folder : diskFolder, name: name)
            let expected = try MameRomSetPersistence.shared.diskSHA1(machine: set, name: disk)
            guard try validDisk(local, expected: expected) else { throw SMBFailure.changed }
            batch.dependencies[name] = row.size
        }
        // Reaudit before publishing. No unrelated library index entries are created.
        let session = Dictionary(uniqueKeysWithValues: batch.dependencies.keys.map { ($0, root.appendingPathComponent($0).path) })
        let remaining = MameSetAuditor.audit(machine: match.machine, format: match.formatName, entries: match.entryKeys,
                                             archiveFileName: source.filename, biosFolder: bios, sessionFiles: session)
        if let disk = remaining.requiredDisks.first { throw Missing(name: disk + ".chd") }
        for problem in remaining.problems {
            switch problem.source {
            case .game: throw Missing(name: problem.fileName)
            case .bios(let set), .device(let set), .parent(let set):
                throw Missing(name: "\(set).zip / \(set).7z · \(problem.fileName)")
            }
        }
    }

    static func find(_ name: String, in rows: [RemoteFileItem], directory: Bool) throws -> RemoteFileItem? {
        let matches = rows.filter { $0.directory == directory && $0.name.caseInsensitiveCompare(name) == .orderedSame }
        guard matches.count <= 1 else { throw RemoteTransferError.unsafe }
        return matches.first
    }

    // MAME util/chd.cpp parse_v3_header ... parse_v5_header. Compare the
    // catalog digest to the CHD header, not the compressed container's bytes.
    static func validDisk(_ url: URL, expected: String?) throws -> Bool {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: 124), data.count >= 16,
              data.prefix(8).elementsEqual("MComprHD".utf8) else { return false }
        func number(_ start: Int) -> Int { data[start..<(start + 4)].reduce(0) { ($0 << 8) | Int($1) } }
        let offset: Int
        switch (number(12), number(8)) {
        case (3, 120): offset = 80
        case (4, 108): offset = 48
        case (5, 124): offset = 84
        default: return false
        }
        guard data.count >= number(8) else { return false }
        guard let expected, !expected.isEmpty else { return true }
        return data[offset..<(offset + 20)].map { String(format: "%02x", $0) }.joined() == expected.lowercased()
    }
}
