//
//  EnvService.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 11/12/26.
//

import Foundation
import CryptoKit
import Citadel

nonisolated struct EnvFileInfo: Sendable, Hashable, Identifiable {
    let name: String
    let size: Int
    let isTracked: Bool
    let isReadable: Bool
    
    var id: String { name }
    
    var isTemplate: Bool {
        [".example", ".sample", ".template", ".dist"].contains { name.hasSuffix($0) }
    }
}

nonisolated struct EnvFileContent: Sendable {
    let name: String
    let text: String
    let hash: String
}

nonisolated struct EnvFolder: Sendable {
    let files: [EnvFileInfo]
    let opened: EnvFileContent?
}

nonisolated enum EnvError: LocalizedError {
    case folderMissing
    case fileMissing(String)
    case notReadable(String)
    case tooLarge(String, Int)
    case notText(String)
    case unexpectedOutput
    case changedOnServer(String)
    case notWritable(String)
    case writeFailed(String, String)
    
    var errorDescription: String? {
        switch self {
        case .changedOnServer(let name):
            return "\(name) was changed on the server after you opened it."
        case .notWritable(let name):
            return "No permission to write \(name)."
        case .writeFailed(let name, let step):
            return "Couldn't save \(name): \(step)."
        case .folderMissing:
            return "This folder no longer exists on the server. Try rescan."
        case .fileMissing(let name):
            return "\(name) no longer exists on the server. Reload the list."
        case .notReadable(let name):
            return "No permission to read \(name)."
        case .tooLarge(let name, let size):
            return "\(name) is too large (\(Int64(size).formatted(.byteCount(style: .file)))). MayDesk only opens files up to \(Int64(SSHService.envSizeLimit).formatted(.byteCount(style: .file)))."
        case .notText(let name):
            return "\(name) isn't a text file."
        case .unexpectedOutput:
            return "Couldn't understand the server's response."
        }
    }
}

nonisolated extension SSHService {
    static let envSizeLimit = 262_144
    
    @concurrent
    static func openEnvFolder (_ target: SSHTarget, folder: String, preferred: String?) async throws -> EnvFolder {
        try await withSession(target) { client, sudoPassword in
            let files = try await listEnvFiles(in: folder, on: client, sudoPassword: sudoPassword)
            let file = files.first { $0.name == preferred } ?? defaultEnvFile(in: files)
            
            guard let file, file.isReadable, file.size <= envSizeLimit else {
                return EnvFolder(files: files, opened: nil)
            }
            let content = try await readEnvFile(file.name, in: folder, on: client, sudoPassword: sudoPassword)
            return EnvFolder(files: files, opened: content)
        }
    }
    
    @concurrent
    static func readEnvFile (_ target: SSHTarget, folder: String, name: String) async throws -> EnvFileContent {
        try await withSession(target) { client, sudoPassword in
            try await readEnvFile(name, in: folder, on: client, sudoPassword: sudoPassword)
        }
    }
    
    @concurrent
    static func writeEnvFile (
        _ target: SSHTarget,
        folder: String,
        name: String,
        expectedHash: String?,
        text: String
    ) async throws -> EnvFileContent {
        try await withSession(target) { client, sudoPassword in
            let path = envPath(name, in: folder)
            let hash: String
            if let expectedHash {
                hash = expectedHash
            } else {
                hash = try await readEnvFile(name, in: folder, on: client, sudoPassword: sudoPassword).hash
            }
            let data = Data(text.utf8)
            let newHash = sha256(data)
            
            let command = "sh -c \(shellQuoted(writeScript)) sh \(shellQuoted(path)) \(hash) \(newHash)"
            let output = try await run(
                command,
                on: client,
                sudoPassword: sudoPassword,
                input: envPayloadMarker + data.base64EncodedString()
            )
            let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            
            if lines.contains(envWriteOK) {
                return try await readEnvFile(name, in: folder, on: client, sudoPassword: sudoPassword)
            }
            if lines.contains(envNoFile) { throw EnvError.fileMissing(name) }
            if lines.contains(envNoWrite) { throw EnvError.notWritable(name) }
            if lines.contains(envChanged) { throw EnvError.changedOnServer(name) }
            if let failure = lines.first(where: { $0.hasPrefix(envFailPrefix) }) {
                let step = String(failure.dropFirst(envFailPrefix.count))
                let message: String
                switch step {
                case "payload": message = "the file didn't arrive intact. Nothing was changed"
                case "tmp": message = "couldn't create a temporary file. Nothing was changed"
                case "backup": message = "couldn't create the backup \(name).bak. Nothing was changed"
                case "write": message = "writing failed. The previous version is in \(name).bak"
                default: message = step
                }
                throw EnvError.writeFailed(name, message)
            }
            throw EnvError.unexpectedOutput
        }
    }
    
    static func sha256 (_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    
    private static let envPayloadMarker = "MAYDESK_PAYLOAD:"
    private static let envWriteOK = "__MAYDESK_ENV_WRITE_OK__"
    private static let envNoWrite = "__MAYDESK_ENV_NO_WRITE__"
    private static let envChanged = "__MAYDESK_ENV_CHANGED__"
    private static let envFailPrefix = "__MAYDESK_ENV_FAIL__"
    
    private static var writeScript: String {
        """
        f="$1"; expected="$2"; newhash="$3"
        sum() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
        [ -f "$f" ] || { echo "\(envNoFile)"; exit 0; }
        [ -w "$f" ] || { echo "\(envNoWrite)"; exit 0; }
        [ "$(sum "$f")" = "$expected" ] || { echo "\(envChanged)"; exit 0; }
        p=""; found=no; i=0
        while [ $i -lt 3 ] && IFS= read -r line; do
          case "$line" in \(envPayloadMarker)*) p="${line#\(envPayloadMarker)}"; found=yes; break ;; esac
          i=$((i+1))
        done
        [ "$found" = yes ] || { echo "\(envFailPrefix)payload"; exit 0; }
        tmp=$(mktemp 2>/dev/null) || { echo "\(envFailPrefix)tmp"; exit 0; }
        { printf '%s' "$p" | base64 -d > "$tmp"; } 2>/dev/null || { printf '%s' "$p" | base64 -D > "$tmp"; } 2>/dev/null
        [ "$(sum "$tmp")" = "$newhash" ] || { rm -f "$tmp"; echo "\(envFailPrefix)payload"; exit 0; }
        cp -p -- "$f" "$f.bak" 2>/dev/null || { rm -f "$tmp"; echo "\(envFailPrefix)backup"; exit 0; }
        cat "$tmp" > "$f" 2>/dev/null || { rm -f "$tmp"; echo "\(envFailPrefix)write"; exit 0; }
        rm -f "$tmp"
        echo "\(envWriteOK)"
        exit 0
        """
    }
    
    static func defaultEnvFile (in files: [EnvFileInfo]) -> EnvFileInfo? {
        files.first { $0.name == ".env" } ?? files.first { !$0.isTemplate } ?? files.first
    }
    
    private static func withSession<T: Sendable> (
        _ target: SSHTarget,
        _ body: (SSHClient, String?) async throws -> T
    ) async throws -> T {
        let password = try password(for: target)
        let client = try await connect(to: target, password: password)
        
        do {
            let result = try await body(client, target.useSudo ? password : nil)
            try? await client.close()
            return result
        } catch {
            try? await client.close()
            throw error
        }
    }
    
    private static let envMissingFolder = "__MAYDESK_ENV_NO_DIR__"
    private static let envNoFile = "__MAYDESK_ENV_NO_FILE__"
    private static let envNoRead = "__MAYDESK_ENV_NO_READ__"
    private static let envTooBig = "__MAYDESK_ENV_TOO_BIG__"
    private static let envBegin = "__MAYDESK_ENV_BEGIN__"
    private static let envEnd = "__MAYDESK_ENV_END__"
    
    private static func listEnvFiles (in folder: String, on client: SSHClient, sudoPassword: String?) async throws -> [EnvFileInfo] {
        let script = """
        cd -- "$1" 2>/dev/null || { echo "\(envMissingFolder)"; exit 0; }
        for f in .env .env.*; do
          [ -f "$f" ] || continue
          case "$f" in *.bak|*.bak.*|*.swp|*.orig|*~) continue ;; esac
          s=$( { wc -c < "$f"; } 2>/dev/null | tr -d ' ')
          r=no; [ -r "$f" ] && r=yes
          t=no; git -c safe.directory="*" ls-files --error-unmatch -- "$f" >/dev/null 2>&1 && t=yes
          printf "E\\t%s\\t%s\\t%s\\t%s\\n" "$f" "${s:-0}" "$r" "$t"
        done
        exit 0
        """
        let command = "sh -c \(shellQuoted(script)) sh \(shellQuoted(folder))"
        let output = try await run(command, on: client, sudoPassword: sudoPassword)
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        
        if lines.contains(envMissingFolder) {
            throw EnvError.folderMissing
        }
        
        let files = lines.compactMap { line -> EnvFileInfo? in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 5, parts[0] == "E", !parts[1].isEmpty else { return nil }
            return EnvFileInfo(
                name: parts[1],
                size: Int(parts[2]) ?? 0,
                isTracked: parts[4] == "yes",
                isReadable: parts[3] == "yes"
            )
        }
        
        return files.sorted { left, right in
            func rank (_ file: EnvFileInfo) -> Int {
                if file.name == ".env" { return 0 }
                return file.isTemplate ? 2 : 1
            }
            let leftRank = rank(left), rightRank = rank(right)
            return leftRank != rightRank ? leftRank < rightRank : left.name < right.name
        }
    }
    
    private static func readEnvFile (_ name: String, in folder: String, on client: SSHClient, sudoPassword: String?) async throws -> EnvFileContent {
        let script = """
        f="$1"
        [ -f "$f" ] || { echo "\(envNoFile)"; exit 0; }
        [ -r "$f" ] || { echo "\(envNoRead)"; exit 0; }
        s=$(wc -c < "$f" | tr -d ' ')
        [ "$s" -gt \(envSizeLimit) ] && { echo "\(envTooBig)$s"; exit 0; }
        echo "\(envBegin)"
        base64 < "$f"
        echo "\(envEnd)"
        exit 0
        """
        let command = "sh -c \(shellQuoted(script)) sh \(shellQuoted(envPath(name, in: folder)))"
        let output = try await run(command, on: client, sudoPassword: sudoPassword)
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        
        if lines.contains(envNoFile) {
            throw EnvError.fileMissing(name)
        }
        if lines.contains(envNoRead) {
            throw EnvError.notReadable(name)
        }
        if let line = lines.first(where: { $0.hasPrefix(envTooBig) }) {
            throw EnvError.tooLarge(name, Int(line.dropFirst(envTooBig.count)) ?? 0)
        }
        guard
            let begin = lines.firstIndex(of: envBegin),
            let end = lines.lastIndex(of: envEnd),
            begin < end,
            let data = Data(base64Encoded: lines[(begin + 1)..<end].joined())
        else {
            throw EnvError.unexpectedOutput
        }
        guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else {
            throw EnvError.notText(name)
        }
        
        let hash = sha256(data)
        return EnvFileContent(name: name, text: text, hash: hash)
    }
    
    private static func envPath (_ name: String, in folder: String) -> String {
        let base = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        return "\(base)/\(name)"
    }
}
