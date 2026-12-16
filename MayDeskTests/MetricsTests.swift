//
//  MetricsTests.swift
//  MayDeskTests
//
//  Created by Galih Dapa Imanda on 15/12/26.
//

import Foundation
import Testing
@testable import MayDesk

struct MetricsTests {
    private let sample = """
    __MAYDESK_STAT__
    cpu  100 0 100 700 100 0 0 0 0 0
    __MAYDESK_STAT__
    cpu  150 0 150 750 150 0 0 0 0 0
    __MAYDESK_MEM__
    MemTotal:        4000000 kB
    MemAvailable:    1000000 kB
    __MAYDESK_LOAD__
    0.84 0.52 0.40 1/234 5678
    __MAYDESK_CPUS__
    2
    __MAYDESK_UPTIME__
    1036800.55 2000000.10
    __MAYDESK_DISK__
    Filesystem     1024-blocks     Used Available Capacity Mounted on
    /dev/sda1         41000000 32000000   8000000      80% /
    tmpfs               100000        0    100000       0% /dev/shm
    /dev/loop0           50000    50000         0     100% /snap/core/1
    /dev/sdb1         10000000  1000000   9000000      10% /mnt/my data
    """
    
    @Test func parsesCPUFromTwoSamples () throws {
        let metrics = MetricsService.parseMetrics(sample)
        let cpu = try #require(metrics.cpuPercent)
        #expect(abs(cpu - 50) < 0.01)
        #expect(metrics.cpuCount == 2)
        #expect(metrics.load == [0.84, 0.52, 0.40])
    }
    
    @Test func parsesMemoryUsingAvailable () throws {
        let metrics = MetricsService.parseMetrics(sample)
        #expect(metrics.memoryTotal == 4_000_000 * 1024)
        #expect(metrics.memoryUsed == 3_000_000 * 1024)
        let percent = try #require(metrics.memoryPercent)
        #expect(abs(percent - 75) < 0.01)
    }
    
    @Test func parsesUptime () {
        let metrics = MetricsService.parseMetrics(sample)
        #expect(metrics.uptime == 1036800.55)
    }
    
    @Test func parsesDisksAndSkipsVirtualMounts () throws {
        let metrics = MetricsService.parseMetrics(sample)
        #expect(metrics.disks.map(\.mount) == ["/", "/mnt/my data"])
        let root = try #require(metrics.mainDisk)
        #expect(root.mount == "/")
        #expect(abs(root.percent - 80) < 0.01)
        #expect(metrics.fullestDisk?.mount == "/")
    }
    
    @Test func warnsWhenDiskReachesThreshold () {
        let metrics = MetricsService.parseMetrics(sample)
        #expect(metrics.warnings.map(\.kind) == [.disk])
        #expect(metrics.warnings.first?.message == "Main disk 80% full")
    }
    
    @Test func warnsOnHighLoadAndMemory () {
        var metrics = ServerMetrics()
        metrics.cpuCount = 2
        metrics.load = [3.2, 1, 1]
        metrics.memoryTotal = 100
        metrics.memoryAvailable = 5
        #expect(metrics.warnings.map(\.kind) == [.cpu, .memory])
    }
    
    @Test func noWarningsBelowThresholds () {
        var metrics = ServerMetrics()
        metrics.cpuCount = 4
        metrics.load = [5.9, 1, 1]
        metrics.memoryTotal = 100
        metrics.memoryAvailable = 11
        metrics.disks = [DiskUsage(filesystem: "/dev/sda1", mount: "/", used: 79, available: 21)]
        #expect(metrics.warnings.isEmpty)
    }
    
    @Test func missingSectionsStayEmpty () {
        let metrics = MetricsService.parseMetrics("__MAYDESK_STAT__\ncpu 1 2 3 4\n")
        #expect(metrics.cpuPercent == nil)
        #expect(metrics.memoryPercent == nil)
        #expect(metrics.disks.isEmpty)
        #expect(metrics.mainDisk == nil)
    }
    
    @Test func parsesPM2ResourceUsage () throws {
        let output = """
        __MAYDESK_PM2_BEGIN__
        [{"name":"api","pm_id":0,"monit":{"memory":52428800,"cpu":3.5},"pm2_env":{"pm_cwd":"/var/www/api","status":"online","exec_mode":"fork_mode","restart_time":4,"pm_uptime":1765000000000}}]
        __MAYDESK_PM2_END__
        """
        guard case .processes(let processes) = SSHService.parsePM2(output) else {
            Issue.record("Expected processes")
            return
        }
        let process = try #require(processes.first)
        #expect(process.name == "api")
        #expect(process.cpu == 3.5)
        #expect(process.memory == 52_428_800)
        #expect(process.restarts == 4)
        #expect(process.startedAt == Date(timeIntervalSince1970: 1_765_000_000))
    }
}
