//
//  VersionHistoryDocument.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/29.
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

struct VersionHistoryDocument {
    struct Release: Identifiable {
        let id: String
        let date: Date?
        let dateText: String
        let numbered: Bool
        let items: [Item]
        let featureID: String?
        let supersededBy: String?

        // An archived release can point to a different item without duplicating its title.
        var summary: String {
            (items.first(where: \.highlighted) ?? items.first)?.summary ?? ""
        }
    }

    struct Run {
        let text: String
        let bold: Bool
    }

    struct Item {
        let runs: [Run]
        let text: String
        let summary: String
        let highlighted: Bool

        init(runs: [Run], highlighted: Bool) {
            self.runs = runs
            self.highlighted = highlighted
            text = runs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            let emphasis = runs.first { $0.bold && !$0.text.allSatisfy(\.isWhitespace) }
            let heading = emphasis?.text ?? Self.firstClause(of: text)
            let title = heading.trimmingCharacters(in: .whitespacesAndNewlines)
            // Capitalize English headings without changing names like iOS or mGBA.
            if title.range(of: #"^[a-z][a-z]"#, options: .regularExpression) != nil {
                summary = title.prefix(1).uppercased() + title.dropFirst()
            } else {
                summary = title
            }
        }

        private static func firstClause(of text: String) -> String {
            // Preserve punctuation in version numbers and filenames.
            let punctuation = #"[，。：；！？,;!?]|[.:](?=\s|$)"#
            guard let separator = text.range(of: punctuation, options: .regularExpression),
                  separator.lowerBound > text.startIndex else { return text }
            return String(text[..<separator.lowerBound])
        }
    }

    struct Month {
        let year: Int
        let month: Int
        let count: Int
    }

    let releases: [Release]
    let months: [Month]

    static func parse(data: Data) throws -> Self {
        let delegate = Parser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), !delegate.releases.isEmpty else {
            throw parser.parserError ?? CocoaError(.fileReadCorruptFile)
        }
        let releases = delegate.releases
        return Self(releases: releases, months: monthlyCounts(for: releases))
    }

    private static func monthlyCounts(for releases: [Release]) -> [Month] {
        let calendar = Calendar(identifier: .gregorian)
        var counts: [Int: Int] = [:]
        for date in releases.compactMap(\.date) {
            let year = calendar.component(.year, from: date)
            let month = calendar.component(.month, from: date)
            counts[year * 12 + month - 1, default: 0] += 1
        }
        guard let first = counts.keys.min(), let last = counts.keys.max() else { return [] }
        return (first...last).map {
            Month(year: $0 / 12, month: $0 % 12 + 1, count: counts[$0, default: 0])
        }
    }
}

private extension VersionHistoryDocument {
    final class Parser: NSObject, XMLParserDelegate {
        private struct Section {
            let featureID: String?
            let supersededBy: String?
            var version = ""
            var dateText = ""
            var numbered = false
            var items: [Item] = []
        }

        private(set) var releases: [Release] = []
        private var seen: Set<String> = []
        private var section: Section?
        private var readingDate = false
        private var highlighted = false
        private var runs: [Run]?
        private var buffer = ""
        private let chineseDate = dateFormatter("yyyy年M月d日")
        private let englishDate = dateFormatter("MMMM d, yyyy")

        private static func dateFormatter(_ pattern: String) -> DateFormatter {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = .current
            formatter.dateFormat = pattern
            formatter.isLenient = false
            return formatter
        }

        private func parseDate(_ text: String) -> Date? {
            let date = text.contains("年")
                ? chineseDate.date(from: text.filter { !$0.isWhitespace })
                : englishDate.date(from: text)
            guard let date else { return nil }
            return Calendar(identifier: .gregorian).date(bySettingHour: 12, minute: 0, second: 0, of: date)
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            switch elementName {
            case "p-section":
                section = Section(featureID: attributes["feature"], supersededBy: attributes["supersededBy"])
            case "i" where runs == nil:
                readingDate = true
            case "p-list":
                // The list identifier is the same key used by What's New.
                guard let id = attributes["id"], id.hasPrefix("v") else { return }
                section?.version = String(id.dropFirst())
                section?.numbered = attributes["style"] == "number"
            case "p-item":
                runs = []
                highlighted = attributes["highlight"] == "true"
            case "b":
                flushRun(bold: false)
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if runs != nil {
                buffer += string
            } else if readingDate {
                section?.dateText += string
            }
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?) {
            switch elementName {
            case "i":
                readingDate = false
            case "b":
                flushRun(bold: true)
            case "p-item":
                flushRun(bold: false)
                if let runs {
                    let item = Item(runs: runs, highlighted: highlighted)
                    if !item.text.isEmpty { section?.items.append(item) }
                }
                runs = nil
            case "p-section":
                defer { section = nil }
                guard let section, !section.version.isEmpty, !section.items.isEmpty,
                      seen.insert(section.version).inserted else { return }
                let dateText = section.dateText.trimmingCharacters(in: .whitespacesAndNewlines)
                releases.append(Release(id: section.version, date: parseDate(dateText), dateText: dateText,
                                        numbered: section.numbered, items: section.items,
                                        featureID: section.featureID, supersededBy: section.supersededBy))
            default:
                break
            }
        }

        // A single run can span multiple XMLParser callbacks, especially around escaped characters.
        private func flushRun(bold: Bool) {
            guard !buffer.isEmpty else { return }
            runs?.append(Run(text: buffer, bold: bold))
            buffer = ""
        }
    }
}
