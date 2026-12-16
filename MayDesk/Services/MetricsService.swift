//
//  MetricsService.swift
//  MayDesk
//
//  Created by Galih Dapa Imanda on 15/12/26.
//

import Foundation
import Citadel

nonisolated struct DiskUsage: Sendable, Hashable {
    let filesystem: String
    let mount: String
    let used: Int64
    let available: Int64
    
    var total: Int64 {
        used + available
    }
    
    var percent: Double {
        total > 0 ? Double(used) / Double(total) * 100 : 0
    }
}

nonisolated struct ServerMetrics: Sendable, Hashable {
    var cpuPercent: Double?
    var cpuCount: Int?
    var load: [Double] = []
    var memoryTotal: Int64?
    var memoryAvailable: Int64?
    var uptime: TimeInterval?
    var disks: [DiskUsage] = []
    
    var memoryUsed: Int64? {
        guard let memoryTotal, let memoryAvailable else { return nil }
        return max(0, memoryTotal - memoryAvailable)
    }
    
    var memoryPercent: Double? {
        guard let memoryTotal, memoryTotal > 0, let memoryUsed else { return nil }
        return Double(memoryUsed) / Double(memoryTotal) * 100
    }
    
    var mainDisk: DiskUsage? {
        disks.first { $0.mount == "/" } ?? disks.max { $0.total < $1.total }
    }
    
    var fullestDisk: DiskUsage? {
        disks.max { $0.percent < $1.percent }
    }
}

nonisolated struct MetricWarning: Sendable, Hashable {
    enum Kind: Sendable, Hashable {
        case cpu
        case memory
        case disk
    }
    
    let kind: Kind
    let message: String
}

nonisolated extension ServerMetrics {
    static let diskWarningPercent = 80.0
    static let memoryWarningPercent = 90.0
    static let loadPerCoreWarning = 1.5
    
    var warnings: [MetricWarning] {
        var warnings: [MetricWarning] = []
        
        if let load = load.first, let cpuCount, cpuCount > 0, load >= Double(cpuCount) * Self.loadPerCoreWarning {
            warnings.append(MetricWarning(
                kind: .cpu,
                message: "High load \(load.formatted(.number.precision(.fractionLength(2)))) on \(cpuCount) \(cpuCount == 1 ? "core" : "cores")"
            ))
        }
        
        if let memoryPercent, memoryPercent >= Self.memoryWarningPercent {
            warnings.append(MetricWarning(kind: .memory, message: "RAM \(Int(memoryPercent.rounded()))% used"))
        }
        
        for disk in disks where disk.percent >= Self.diskWarningPercent {
            let percent = Int(disk.percent.rounded())
            let message = disk.mount == "/" ? "Main disk \(percent)% full" : "Disk \(percent)% full on \(disk.mount)"
            warnings.append(MetricWarning(kind: .disk, message: message))
        }
        
        return warnings
    }
}

nonisolated struct ServerHealth: Sendable {
    let metrics: ServerMetrics
    let pm2: PM2Snapshot
    let checkedAt: Date
}

nonisolated enum MetricsService {
    private static let statMarker = "__MAYDESK_STAT__"
    private static let memMarker = "__MAYDESK_MEM__"
    private static let loadMarker = "__MAYDESK_LOAD__"
    private static let cpusMarker = "__MAYDESK_CPUS__"
    private static let uptimeMarker = "__MAYDESK_UPTIME__"
    private static let diskMarker = "__MAYDESK_DISK__"
    
    private static let ignoredFilesystems: Set<String> = ["tmpfs", "devtmpfs", "udev", "overlay", "none", "shm", "efivarfs"]
    
    static var metricsCommand: String {
        let script = """
        echo \(statMarker); head -n 1 /proc/stat 2>/dev/null
        sleep 0.5
        echo \(statMarker); head -n 1 /proc/stat 2>/dev/null
        echo \(memMarker); grep -E '^(MemTotal|MemAvailable):' /proc/meminfo 2>/dev/null
        echo \(loadMarker); cat /proc/loadavg 2>/dev/null
        echo \(cpusMarker); nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null
        echo \(uptimeMarker); cat /proc/uptime 2>/dev/null
        echo \(diskMarker); df -P -k -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null || df -P -k 2>/dev/null
        exit 0
        """
        return "sh -c \(SSHService.shellQuoted(script))"
    }
    
    @MainActor
    static func health (of server: Server) async throws -> ServerHealth {
        try await health(of: SSHTarget(server))
    }
    
    @concurrent
    static func health (of target: SSHTarget) async throws -> ServerHealth {
        let password = try SSHService.password(for: target)
        let client = try await SSHService.connect(to: target, password: password)
        
        do {
            try Task.checkCancellation()
            let output = try await SSHService.run(metricsCommand, on: client, sudoPassword: nil)
            let metrics = parseMetrics(output)
            
            try Task.checkCancellation()
            let pm2: PM2Snapshot
            do {
                let pm2Output = try await SSHService.run(SSHService.pm2Command, on: client, sudoPassword: target.useSudo ? password : nil)
                pm2 = SSHService.parsePM2(pm2Output)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                pm2 = .failed(error.localizedDescription)
            }
            
            try await client.close()
            return ServerHealth(metrics: metrics, pm2: pm2, checkedAt: .now)
        } catch {
            try? await client.close()
            throw error
        }
    }
    
    static func parseMetrics (_ output: String) -> ServerMetrics {
        var sections: [String: [String]] = [:]
        var stats: [[Int64]] = []
        var current: String?
        
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("__MAYDESK_") && line.hasSuffix("__") {
                current = line
                continue
            }
            guard let current, !line.isEmpty else { continue }
            if current == statMarker {
                if let values = cpuValues(from: line) {
                    stats.append(values)
                }
            } else {
                sections[current, default: []].append(line)
            }
        }
        
        var metrics = ServerMetrics()
        
        if stats.count >= 2 {
            metrics.cpuPercent = cpuPercent(from: stats[0], to: stats[1])
        }
        
        for line in sections[memMarker] ?? [] {
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 2, let kilobytes = Int64(parts[1]) else { continue }
            if parts[0] == "MemTotal:" {
                metrics.memoryTotal = kilobytes * 1024
            } else if parts[0] == "MemAvailable:" {
                metrics.memoryAvailable = kilobytes * 1024
            }
        }
        
        if let line = sections[loadMarker]?.first {
            metrics.load = line.split(whereSeparator: \.isWhitespace).prefix(3).compactMap { Double($0) }
        }
        
        if let line = sections[cpusMarker]?.first, let count = Int(line), count > 0 {
            metrics.cpuCount = count
        }
        
        if let line = sections[uptimeMarker]?.first, let first = line.split(whereSeparator: \.isWhitespace).first {
            metrics.uptime = TimeInterval(first)
        }
        
        metrics.disks = parseDisks(sections[diskMarker] ?? [])
        
        return metrics
    }
    
    private static func cpuValues (from line: String) -> [Int64]? {
        let parts = line.split(whereSeparator: \.isWhitespace)
        guard parts.first == "cpu", parts.count >= 5 else { return nil }
        let values = parts.dropFirst().prefix(8).compactMap { Int64($0) }
        return values.count >= 4 ? values : nil
    }
    
    private static func cpuPercent (from first: [Int64], to second: [Int64]) -> Double? {
        func idle (_ values: [Int64]) -> Int64 {
            values[3] + (values.count > 4 ? values[4] : 0)
        }
        let count = min(first.count, second.count)
        let total = second.prefix(count).reduce(0, +) - first.prefix(count).reduce(0, +)
        let idleDelta = idle(second) - idle(first)
        guard total > 0 else { return nil }
        return min(100, max(0, Double(total - idleDelta) / Double(total) * 100))
    }
    
    private static func parseDisks (_ lines: [String]) -> [DiskUsage] {
        var seen: Set<String> = []
        
        return lines.compactMap { line in
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard
                parts.count >= 6,
                let used = Int64(parts[2]),
                let available = Int64(parts[3])
            else { return nil }
            
            let filesystem = parts[0]
            let mount = parts[5...].joined(separator: " ")
            guard
                !ignoredFilesystems.contains(filesystem),
                !filesystem.hasPrefix("/dev/loop"),
                !mount.hasPrefix("/snap/"),
                !mount.hasPrefix("/run"),
                !mount.hasPrefix("/sys"),
                !mount.hasPrefix("/proc"),
                !mount.hasPrefix("/dev"),
                used + available > 0,
                seen.insert(mount).inserted
            else { return nil }
            
            return DiskUsage(filesystem: filesystem, mount: mount, used: used * 1024, available: available * 1024)
        }
    }
}
