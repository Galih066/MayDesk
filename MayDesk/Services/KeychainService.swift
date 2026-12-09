//
//  KeychainService.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 09/12/26.
//

import Foundation
import Security

enum KeychainService {
    private static let service = "maydesk-org.MayDesk.server"
    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
    
    @discardableResult
    static func save (_ password: String, for account: String) -> Bool {
        SecItemDelete(baseQuery(account) as CFDictionary)
        var query = baseQuery(account)
        query[kSecValueData as String] = Data(password.utf8)
        
        let status = SecItemAdd(query as CFDictionary, nil)
        print("Keychain save:", status, SecCopyErrorMessageString(status, nil) ?? "")
        return status == errSecSuccess
    }
    
    static func read (for account: String) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        
        return String(decoding: data, as: UTF8.self)
    }
    
    static func delete (for account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }
}
