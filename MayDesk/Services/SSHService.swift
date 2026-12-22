//
//  SSHService.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 09/12/26.
//

import Foundation
import Citadel
import NIOCore

enum SSHError: LocalizedError {
    case missingPassword
    case sudoWrongPassword
    case notSudoer
    case sudoFailed(String)
    case connectTimeout(String)
    
    var errorDescription: String? {
        switch self {
            case .connectTimeout(let host): return "Couldn't connect to \(host) within 30 seconds. Check that the server is online and reachable from this Mac."
            case .missingPassword: return "Password not saved on Keychain"
            case .sudoWrongPassword: return "sudo rejected the password"
            case .notSudoer: return "This user is not allowed to use sudo"
            case .sudoFailed(let message): return message.isEmpty ? "sudo failed" : "sudo failed: \(message)"
        }
    }
}

nonisolated struct SSHTarget: Sendable {
    let host: String
    let port: Int
    let username: String
    let credentialId: String
    let useSudo: Bool
    
    @MainActor
    init (_ server: Server) {
        host = server.host
        port = server.port
        username = server.username
        credentialId = server.credentialId.uuidString
        useSudo = server.useSudo
    }
}

nonisolated enum SSHService {
    static func password (for target: SSHTarget) throws -> String {
        guard let password = KeychainService.read(for: target.credentialId) else {
            throw SSHError.missingPassword
        }
        return password
    }
    
    @concurrent
    static func connect (to target: SSHTarget) async throws -> SSHClient {
        try await connect(to: target, password: password(for: target))
    }
    
    static let connectTimeout: Duration = .seconds(30)
    
    @concurrent
    static func connect (to target: SSHTarget, password: String) async throws -> SSHClient {
        let clock = ContinuousClock()
        let deadline = clock.now + connectTimeout
        
        while true {
            let remaining = deadline - clock.now
            guard remaining > .seconds(1) else { throw SSHError.connectTimeout(target.host) }
            
            do {
                return try await attemptConnect(to: target, password: password, within: remaining)
            } catch let error as ChannelError {
                guard case .connectTimeout = error else { throw error }
                if deadline - clock.now < .seconds(3) {
                    throw SSHError.connectTimeout(target.host)
                }
            }
        }
    }
    
    private static func attemptConnect (to target: SSHTarget, password: String, within limit: Duration) async throws -> SSHClient {
        let gate = ConnectGate()
        
        return try await withCheckedThrowingContinuation { continuation in
            gate.install(continuation)
            
            Task {
                do {
                    let client = try await SSHClient.connect(
                        host: target.host,
                        port: target.port,
                        authenticationMethod: .passwordBased(username: target.username, password: password),
                        hostKeyValidator: .acceptAnything(),
                        reconnect: .never,
                        connectTimeout: .seconds(max(1, limit.components.seconds))
                    )
                    if !gate.resume(with: .success(client)) {
                        try? await client.close()
                    }
                } catch {
                    gate.resume(with: .failure(error))
                }
            }
            
            Task {
                try? await Task.sleep(for: limit)
                gate.resume(with: .failure(SSHError.connectTimeout(target.host)))
            }
        }
    }
    
    @MainActor
    static func testConnection (_ server: Server) async throws -> String {
        try await testConnection(SSHTarget(server))
    }
    
    @concurrent
    static func testConnection (_ target: SSHTarget) async throws -> String {
        let client = try await connect(to: target)
        
        do {
            let output = try await client.executeCommand("whoami && hostname", mergeStreams: true)
            
            try await client.close()
            
            return String(buffer: output).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            try? await client.close()
            throw error
        }
    }
    
    @concurrent
    static func inspect (
        _ target: SSHTarget,
        remoteURL: String,
        knownPaths: [String],
        projectsPaths: [String],
        onPhase: @escaping @Sendable @MainActor (InspectPhase) -> Void
    ) async throws -> Inspection {
        let password = try password(for: target)
        let client = try await connect(to: target, password: password)
        let sudoPassword = target.useSudo ? password : nil
        
        do {
            try Task.checkCancellation()
            
            var paths = knownPaths
            let discovered = paths.isEmpty
            
            if discovered {
                guard !projectsPaths.isEmpty else {
                    try await client.close()
                    return .noProjectsPath
                }
                
                await onPhase(.scanning)
                let output = try await run(scanCommand(for: projectsPaths), on: client, sudoPassword: sudoPassword)
                
                switch parseScan(output, rootCount: projectsPaths.count) {
                case .missingDirectory:
                    try await client.close()
                    return .missingDirectory
                case .repos(let repos):
                    let wanted = Repo.normalizedRemote(remoteURL)
                    paths = repos
                        .filter { Repo.normalizedRemote($0.remoteURL) == wanted }
                        .map(\.path)
                }
                
                guard !paths.isEmpty else {
                    try await client.close()
                    return .notFound
                }
            }
            
            try Task.checkCancellation()
            await onPhase(.reading)
            let output = try await run(gitStateCommand(for: paths), on: client, sudoPassword: sudoPassword)
            let states = parseGitStates(output)
            
            try Task.checkCancellation()
            let pm2: PM2Snapshot
            do {
                pm2 = parsePM2(try await run(pm2Command, on: client, sudoPassword: sudoPassword))
            } catch {
                pm2 = .failed(error.localizedDescription)
            }
            try await client.close()
            
            return .found(states, discovered: discovered, pm2: pm2)
        } catch {
            try? await client.close()
            throw error
        }
    }
    
    static func run (_ command: String, on client: SSHClient, sudoPassword: String?, input: String? = nil) async throws -> String {
        if sudoPassword == nil, input == nil {
            return String(buffer: try await client.executeCommand(command))
        }
        
        var stdout = ""
        var stderr = ""
        let fullCommand = sudoPassword == nil ? command : "sudo -S -p '' -H -- \(command)"
        var stdin = ""
        if let sudoPassword { stdin += sudoPassword + "\n" }
        if let input { stdin += input + "\n" }
        let payload = stdin
        
        do {
            try await client.withExec(fullCommand) { inbound, outbound in
                try await outbound.write(ByteBuffer(string: payload))
                
                for try await chunk in inbound {
                    switch chunk {
                    case .stdout(let buffer):
                        stdout += String(buffer: buffer)
                    case .stderr(let buffer):
                        stderr += String(buffer: buffer)
                        if stderr.contains("Sorry, try again") || stderr.localizedCaseInsensitiveContains("incorrect password") {
                            throw SSHError.sudoWrongPassword
                        }
                    }
                }
            }
        } catch let error as SSHClient.CommandFailed {
            throw (sudoPassword == nil ? nil : sudoError(from: stderr)) ?? error
        } catch let error as ChannelError {
            switch error {
            case .alreadyClosed, .inputClosed, .outputClosed, .eof, .ioOnClosedChannel:
                if sudoPassword != nil, stdout.isEmpty, let sudoError = sudoError(from: stderr) {
                    throw sudoError
                }
            default:
                throw error
            }
        }
        
        return stdout
    }
    
    private static func sudoError (from stderr: String) -> SSHError? {
        if stderr.contains("not in the sudoers") || stderr.contains("is not allowed to") {
            return .notSudoer
        }
        let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? nil : .sudoFailed(message)
    }
    
    private static let missingDirectoryMarker = "__MAYDESK_NO_DIR__"
    
    static func scanCommand (for projectsPaths: [String]) -> String {
        let script = """
        for root in "$@"; do
          (
            if ! cd -- "$root" 2>/dev/null; then
              printf "%s\\t%s\\n" "\(missingDirectoryMarker)" "$root"
              exit 0
            fi
            if [ -d ".git" ]; then
              u=$(git -C . -c safe.directory="*" config --get remote.origin.url 2>/dev/null)
              printf "%s\\t%s\\n" "$PWD" "$u"
            fi
            for d in */; do
              [ -d "$d.git" ] || continue
              u=$(git -C "$d" -c safe.directory="*" config --get remote.origin.url 2>/dev/null)
              printf "%s\\t%s\\n" "$PWD/${d%/}" "$u"
            done
          )
        done
        exit 0
        """
        let arguments = projectsPaths.map(shellQuoted).joined(separator: " ")
        return "sh -c \(shellQuoted(script)) sh \(arguments)"
    }
    
    static func shellQuoted (_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    
    static func parseScan (_ output: String, rootCount: Int) -> ProjectScan {
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        var missing = 0
        var seen: Set<String> = []
        var repos: [DiscoveredRepo] = []
        
        for line in lines {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard let first = parts.first, !first.isEmpty else { continue }
            if first == missingDirectoryMarker {
                missing += 1
                continue
            }
            let path = String(first)
            guard seen.insert(path).inserted else { continue }
            repos.append(DiscoveredRepo(path: path, remoteURL: parts.count > 1 ? String(parts[1]) : ""))
        }
        
        if repos.isEmpty, missing > 0, missing >= rootCount {
            return .missingDirectory
        }
        return .repos(repos)
    }
    
    private static func gitStateCommand (for paths: [String]) -> String {
        let script = """
        for p in "$@"; do
          b=$(git -C "$p" -c safe.directory="*" rev-parse --abbrev-ref HEAD 2>/dev/null)
          s=$(git -C "$p" -c safe.directory="*" rev-parse HEAD 2>/dev/null)
          gd=$(git -C "$p" -c safe.directory="*" rev-parse --git-dir 2>/dev/null)
          case "$gd" in /*) ;; "") gd="$p/.git" ;; *) gd="$p/$gd" ;; esac
          op=none
          [ -f "$gd/MERGE_HEAD" ] && op=merge
          if [ -d "$gd/rebase-merge" ] || [ -d "$gd/rebase-apply" ]; then op=rebase; fi
          printf "P\\t%s\\t%s\\t%s\\t%s\\n" "$p" "$b" "$s" "$op"
          git -C "$p" -c safe.directory="*" status --porcelain 2>/dev/null | while IFS= read -r l; do
            printf "F\\t%s\\n" "$l"
          done
        done
        exit 0
        """
        let arguments = paths.map(shellQuoted).joined(separator: " ")
        return "sh -c \(shellQuoted(script)) sh \(arguments)"
    }
    
    private static func parseGitStates (_ output: String) -> [GitState] {
        var states: [GitState] = []
        
        for line in output.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("P\t") {
                let parts = line.split(separator: "\t", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 5, !parts[1].isEmpty else { continue }
                states.append(GitState(
                    path: parts[1],
                    branch: parts[2],
                    sha: parts[3],
                    operation: GitOperation(rawValue: parts[4]) ?? .none,
                    changes: []
                ))
            } else if line.hasPrefix("F\t"), !states.isEmpty, let change = LocalChange(porcelain: String(line.dropFirst(2))) {
                states[states.count - 1].changes.append(change)
            }
        }
        return states
    }
    
    private static let pm2Begin = "__MAYDESK_PM2_BEGIN__"
    private static let pm2End = "__MAYDESK_PM2_END__"
    private static let pm2Missing = "__MAYDESK_PM2_MISSING__"
    
    private static let nodePathSetup = """
    md_homes="$HOME"
    md_pw=$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f6)
    [ -n "$md_pw" ] && md_homes="$md_homes $md_pw"
    [ "$(id -u)" = 0 ] && md_homes="$md_homes /root"
    if ! command -v pm2 >/dev/null 2>&1 || ! command -v node >/dev/null 2>&1; then
      for md_h in $md_homes; do
        if [ -s "$md_h/.nvm/nvm.sh" ]; then NVM_DIR="$md_h/.nvm"; export NVM_DIR; . "$NVM_DIR/nvm.sh" >/dev/null 2>&1; fi
        command -v pm2 >/dev/null 2>&1 && break
        md_d=$(ls -d "$md_h"/.nvm/versions/node/*/bin 2>/dev/null | sort -V | tail -n 1)
        md_found=no
        for md_c in "$md_d" "$md_h/.npm-global/bin" "$md_h/.volta/bin"; do
          if [ -n "$md_c" ] && [ -x "$md_c/pm2" ]; then PATH="$md_c:$PATH"; export PATH; md_found=yes; break; fi
        done
        [ "$md_found" = yes ] && break
      done
    fi
    if ! command -v pm2 >/dev/null 2>&1; then
      for md_c in /usr/local/bin /usr/local/nvm/versions/node/*/bin /opt/nvm/versions/node/*/bin; do
        if [ -x "$md_c/pm2" ]; then PATH="$md_c:$PATH"; export PATH; break; fi
      done
    fi
    if [ -z "$PM2_HOME" ]; then
      md_pm2_homes="$md_pw"
      [ "$(id -u)" = 0 ] && md_pm2_homes="$md_pm2_homes /root"
      for md_h in $md_pm2_homes "$HOME"; do
        if [ -n "$md_h" ] && [ -d "$md_h/.pm2" ]; then PM2_HOME="$md_h/.pm2"; export PM2_HOME; break; fi
      done
    fi
    """
    
    static var pm2Command: String {
        let script = """
        \(nodePathSetup)
        if command -v pm2 >/dev/null 2>&1; then
          echo "\(pm2Begin)"
          pm2 jlist 2>/dev/null
          echo ""
          echo "\(pm2End)"
        else
          echo "\(pm2Missing)"
        fi
        exit 0
        """
        return "bash -ilc \(shellQuoted(script)) 2>/dev/null"
    }
    
    private struct PM2Entry: Decodable {
        struct Env: Decodable {
            let pmCwd: String?
            let pmExecPath: String?
            let status: String?
            let execMode: String?
            let restartTime: Int?
            let pmUptime: Double?
            
            enum CodingKeys: String, CodingKey {
                case pmCwd = "pm_cwd"
                case pmExecPath = "pm_exec_path"
                case status
                case execMode = "exec_mode"
                case restartTime = "restart_time"
                case pmUptime = "pm_uptime"
            }
        }
        
        struct Monit: Decodable {
            let memory: Int64?
            let cpu: Double?
        }
        
        let name: String
        let pmID: Int
        let env: Env
        let monit: Monit?
        
        enum CodingKeys: String, CodingKey {
            case name
            case pmID = "pm_id"
            case env = "pm2_env"
            case monit
        }
    }
    
    static func parsePM2 (_ output: String) -> PM2Snapshot {
        if output.contains(pm2Missing) {
            return .missing
        }
        guard
            let begin = output.range(of: pm2Begin),
            let end = output.range(of: pm2End, range: begin.upperBound..<output.endIndex)
        else {
            return .failed("Couldn't read the PM2 process list")
        }
        
        let body = output[begin.upperBound..<end.lowerBound]
        guard let open = body.firstIndex(of: "["), let close = body.lastIndex(of: "]") else {
            return .processes([])
        }
        
        do {
            let entries = try JSONDecoder().decode([PM2Entry].self, from: Data(body[open...close].utf8))
            return .processes(entries.map { entry in
                PM2Process(
                    name: entry.name,
                    id: entry.pmID,
                    cwd: entry.env.pmCwd ?? "",
                    execPath: entry.env.pmExecPath ?? "",
                    status: entry.env.status ?? "unknown",
                    isCluster: entry.env.execMode?.contains("cluster") ?? false,
                    restarts: entry.env.restartTime ?? 0,
                    cpu: entry.monit?.cpu ?? 0,
                    memory: entry.monit?.memory ?? 0,
                    startedAt: entry.env.pmUptime.map { Date(timeIntervalSince1970: $0 / 1000) }
                )
            })
        } catch {
            return .failed("Couldn't read the PM2 process list")
        }
    }
}

nonisolated extension SSHService {
    @concurrent
    static func deploy (
        _ target: SSHTarget,
        plan: DeployPlan,
        onEvent: @escaping @Sendable @MainActor (DeployEvent) -> Void
    ) async throws -> Bool {
        let password = try password(for: target)
        let client = try await connect(to: target, password: password)
        let sudoPassword = target.useSudo ? password : nil
        let output: @Sendable @MainActor (String) -> Void = { onEvent(.output($0)) }
        
        do {
            if plan.pull {
                await onEvent(.started(.pull))
                var result = try await stream(pullScript(path: plan.path, withToken: false), on: client, sudoPassword: sudoPassword, input: nil, onOutput: output)
                
                if result.code != 0, isAuthFailure(result.output), let token = plan.githubToken, !token.isEmpty {
                    await onEvent(.output("Server credentials were rejected. Retrying with your GitHub token…\n"))
                    result = try await stream(pullScript(path: plan.path, withToken: true), on: client, sudoPassword: sudoPassword, input: tokenMarker + token, onOutput: output)
                }
                
                await onEvent(.finished(.pull, success: result.code == 0))
                guard result.code == 0 else {
                    try? await client.close()
                    return false
                }
            }
            
            for (index, command) in plan.commands.enumerated() {
                let step = DeployStep.command(index, command)
                await onEvent(.started(step))
                let script = "cd -- \(shellQuoted(plan.path)) || exit 97\n\(command)"
                let result = try await stream(script, on: client, sudoPassword: sudoPassword, input: nil, onOutput: output)
                await onEvent(.finished(step, success: result.code == 0))
                guard result.code == 0 else {
                    try? await client.close()
                    return false
                }
            }
            
            for process in plan.processes {
                let step = DeployStep.restart(process.name)
                await onEvent(.started(step))
                let result = try await stream("pm2 \(process.action) \(shellQuoted(process.name))", on: client, sudoPassword: sudoPassword, input: nil, onOutput: output)
                await onEvent(.finished(step, success: result.code == 0))
                guard result.code == 0 else {
                    try? await client.close()
                    return false
                }
            }
            
            guard !plan.processes.isEmpty else {
                try? await client.close()
                return true
            }
            
            await onEvent(.started(.verify))
            try await Task.sleep(for: .seconds(3))
            let verified = await verify(plan.processes.map(\.name), on: client, sudoPassword: sudoPassword, onOutput: output)
            await onEvent(.finished(.verify, success: verified))
            
            try? await client.close()
            return verified
        } catch {
            try? await client.close()
            throw error
        }
    }
    
    private static let exitMarker = "__MAYDESK_EXIT__"
    private static let tokenMarker = "MAYDESK_TOKEN:"
    
    private static func pullScript (path: String, withToken: Bool) -> String {
        let git = "GIT_TERMINAL_PROMPT=0 git -c safe.directory='*'"
        var lines = [
            "cd -- \(shellQuoted(path)) || exit 97",
            "echo \"Previous commit: $(git -c safe.directory='*' rev-parse --short HEAD)\"",
            "set --",
            "if ! git -c safe.directory='*' rev-parse --abbrev-ref --symbolic-full-name '@{u}' >/dev/null 2>&1; then",
            "  b=$(git -c safe.directory='*' symbolic-ref --short -q HEAD)",
            "  [ -n \"$b\" ] || { echo \"The server isn't on a branch, so it can't be pulled.\"; exit 95; }",
            "  echo \"No upstream branch set. Pulling origin/$b.\"",
            "  set -- origin \"$b\"",
            "fi"
        ]
        if withToken {
            lines.append("MAYDESK_TOKEN=\"\"; i=0")
            lines.append("while [ $i -lt 3 ] && IFS= read -r line; do case \"$line\" in \(tokenMarker)*) MAYDESK_TOKEN=\"${line#\(tokenMarker)}\"; break ;; esac; i=$((i+1)); done")
            lines.append("unset line")
            lines.append("[ -n \"$MAYDESK_TOKEN\" ] || { echo \"MayDesk couldn't pass the GitHub token to the server.\"; exit 96; }")
            lines.append("export MAYDESK_TOKEN")
            lines.append("\(git) -c credential.helper= -c credential.helper='!f() { echo username=x-access-token; echo \"password=$MAYDESK_TOKEN\"; }; f' pull --ff-only \"$@\"")
        } else {
            lines.append("\(git) pull --ff-only \"$@\"")
        }
        return lines.joined(separator: "\n")
    }
    
    private static func isAuthFailure (_ output: String) -> Bool {
        let text = output.lowercased()
        return ["could not read username", "terminal prompts disabled", "authentication failed", "invalid username or password"]
            .contains { text.contains($0) }
    }
    
    private static func verify (
        _ names: [String],
        on client: SSHClient,
        sudoPassword: String?,
        onOutput: @escaping @Sendable @MainActor (String) -> Void
    ) async -> Bool {
        let snapshot: PM2Snapshot
        do {
            snapshot = parsePM2(try await run(pm2Command, on: client, sudoPassword: sudoPassword))
        } catch {
            await onOutput("Couldn't read PM2 status: \(error.localizedDescription)\n")
            return false
        }
        
        guard case .processes(let processes) = snapshot else {
            await onOutput("Couldn't read PM2 status after restart.\n")
            return false
        }
        
        var allOnline = true
        for name in names {
            let status = processes.first { $0.name == name }?.status ?? "not found"
            await onOutput("\(name): \(status)\n")
            if status != "online" {
                allOnline = false
            }
        }
        return allOnline
    }
    
    private static func stream (
        _ script: String,
        on client: SSHClient,
        sudoPassword: String?,
        input: String?,
        onOutput: @escaping @Sendable @MainActor (String) -> Void
    ) async throws -> (code: Int, output: String) {
        let wrapped = "\(nodePathSetup)\n(\n\(script)\n) 2>&1\necho \"\(exitMarker)$?\""
        let shellCommand = "bash -ilc \(shellQuoted(wrapped))"
        let command = sudoPassword == nil ? shellCommand : "sudo -S -p '' -H -- \(shellCommand)"
        
        var collected = ""
        var stderrText = ""
        var exitCode: Int?
        var pending = ""
        
        func consume (_ text: String) async {
            pending += text
            while let newline = pending.firstIndex(of: "\n") {
                let line = String(pending[..<newline])
                pending.removeSubrange(...newline)
                
                if line.hasPrefix(exitMarker) {
                    exitCode = Int(line.dropFirst(exitMarker.count).trimmingCharacters(in: .whitespaces))
                } else {
                    collected += line + "\n"
                    await onOutput(line + "\n")
                }
            }
        }
        
        do {
            try await client.withExec(command) { inbound, outbound in
                var stdin = ""
                if let sudoPassword { stdin += sudoPassword + "\n" }
                if let input { stdin += input + "\n" }
                if !stdin.isEmpty {
                    try await outbound.write(ByteBuffer(string: stdin))
                }
                
                for try await chunk in inbound {
                    switch chunk {
                    case .stdout(let buffer):
                        await consume(String(buffer: buffer))
                    case .stderr(let buffer):
                        stderrText += String(buffer: buffer)
                        if stderrText.contains("Sorry, try again") || stderrText.localizedCaseInsensitiveContains("incorrect password") {
                            throw SSHError.sudoWrongPassword
                        }
                    }
                }
            }
        } catch is SSHClient.CommandFailed {
        } catch let error as ChannelError {
            switch error {
            case .alreadyClosed, .inputClosed, .outputClosed, .eof, .ioOnClosedChannel:
                break
            default:
                throw error
            }
        }
        
        if !pending.isEmpty {
            await consume("\n")
        }
        
        guard let exitCode else {
            if let sudoError = sudoError(from: stderrText) {
                throw sudoError
            }
            return (-1, collected)
        }
        return (exitCode, collected)
    }
}

nonisolated struct PM2Target: Sendable, Hashable {
    let name: String
    let action: String
}

nonisolated struct DeployPlan: Sendable {
    let path: String
    let pull: Bool
    let commands: [String]
    let processes: [PM2Target]
    let githubToken: String?
}

nonisolated enum DeployStep: Sendable, Hashable {
    case pull
    case command(Int, String)
    case restart(String)
    case verify
}

nonisolated enum DeployEvent: Sendable {
    case started(DeployStep)
    case output(String)
    case finished(DeployStep, success: Bool)
}

nonisolated struct PM2Process: Sendable, Hashable {
    let name: String
    let id: Int
    let cwd: String
    let execPath: String
    let status: String
    let isCluster: Bool
    let restarts: Int
    var cpu: Double = 0
    var memory: Int64 = 0
    var startedAt: Date? = nil
    
    var restartAction: String {
        isCluster ? "reload" : "restart"
    }
    
    func runs (from folder: String) -> Bool {
        let base = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        return cwd == base || cwd.hasPrefix(base + "/") || execPath.hasPrefix(base + "/")
    }
}

nonisolated enum PM2Snapshot: Sendable {
    case missing
    case failed(String)
    case processes([PM2Process])
}

nonisolated struct DiscoveredRepo: Sendable {
    let path: String
    let remoteURL: String
}

nonisolated enum ProjectScan: Sendable {
    case missingDirectory
    case repos([DiscoveredRepo])
}

nonisolated enum GitOperation: String, Sendable {
    case none
    case merge
    case rebase
}

nonisolated struct LocalChange: Sendable, Hashable {
    enum Kind: Sendable {
        case modified
        case untracked
        case unmerged
    }
    
    let path: String
    let kind: Kind
    
    init? (porcelain line: String) {
        guard line.count > 3 else { return nil }
        let code = String(line.prefix(2))
        var file = String(line.dropFirst(3))
        
        if let arrow = file.range(of: " -> ") {
            file = String(file[arrow.upperBound...])
        }
        if file.hasPrefix("\""), file.hasSuffix("\""), file.count >= 2 {
            file = String(file.dropFirst().dropLast())
        }
        
        path = file
        switch code {
        case "??": kind = .untracked
        case "DD", "AU", "UD", "UA", "DU", "AA", "UU": kind = .unmerged
        default: kind = .modified
        }
    }
}

nonisolated struct GitState: Sendable {
    let path: String
    let branch: String
    let sha: String
    let operation: GitOperation
    var changes: [LocalChange]
}

nonisolated enum InspectPhase: Sendable {
    case scanning
    case reading
}

nonisolated enum Inspection: Sendable {
    case noProjectsPath
    case missingDirectory
    case notFound
    case found([GitState], discovered: Bool, pm2: PM2Snapshot)
}

nonisolated private final class ConnectGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<SSHClient, Error>?
    
    func install (_ continuation: CheckedContinuation<SSHClient, Error>) {
        lock.withLock { self.continuation = continuation }
    }
    
    @discardableResult
    func resume (with result: Result<SSHClient, Error>) -> Bool {
        let pending = lock.withLock {
            let pending = continuation
            continuation = nil
            return pending
        }
        guard let pending else { return false }
        pending.resume(with: result)
        return true
    }
}
