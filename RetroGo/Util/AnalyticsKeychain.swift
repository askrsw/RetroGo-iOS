//
//  AnalyticsKeychain.swift
//  RetroGo
//
//  Created by haharsw on 2026/12/13.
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
import Security
import os

enum AnalyticsKeychain {
    private static var query: [String: Any] {
        let base = Bundle.main.bundleIdentifier ?? "com.retrogo"
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "\(base).install-id",
                kSecAttrAccount as String: "install_id"]
    }

    private enum ReadError: Error { case unavailable }

    // Resolve once on the analytics worker. A read failure must not replace an
    // existing item or classify a locked keychain as a fresh installation.
    private static let stored: Result<UUID?, Error> = Result {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let value = UUID(uuidString: String(decoding: data, as: UTF8.self)) else {
            throw ReadError.unavailable
        }
        return value
    }

    static func hasStoredInstallID() throws -> Bool {
        try stored.get() != nil
    }

    static let installID: UUID = {
        let generated = UUID()
        do {
            if let existing = try stored.get() { return existing }
            var item = query
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            item[kSecValueData as String] = Data(generated.uuidString.utf8)
            if SecItemAdd(item as CFDictionary, nil) != errSecSuccess {
                RetroGoLogger.analytics.notice("Install ID storage failed, using a temporary ID")
            }
        } catch {
            RetroGoLogger.analytics.notice("Install ID unavailable, using a temporary ID")
        }
        return generated
    }()
}
