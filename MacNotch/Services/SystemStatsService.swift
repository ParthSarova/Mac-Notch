// SystemStatsService.swift
// CPU, memory, battery, network stats via public sysctl / IOKit / Network APIs.

import Foundation
import IOKit.ps
import Combine
import AppKit

@MainActor
final class SystemStatsService: ObservableObject {
    static let shared = SystemStatsService()

    @Published var cpuUsage: Double = 0       // 0–100
    @Published var memUsage: Double = 0       // 0–100
    @Published var batteryPercent: Int?
    @Published var isCharging: Bool = false
    @Published var isConnectedToPower: Bool = false
    @Published var networkUp: Double = 0      // bytes/s
    @Published var networkDown: Double = 0    // bytes/s

    private var timer: AnyCancellable?
    private var powerSourceRunLoopSource: CFRunLoopSource?
    /// Number of visible views that display CPU/RAM. Those are only sampled while > 0.
    private var liveStatsClients = 0
    private var prevNetStats: (up: UInt64, down: UInt64) = (0, 0)
    private var prevCPU: (user: UInt32, sys: UInt32, idle: UInt32) = (0, 0, 0)
    private var hasReadInitialPowerState = false

    private init() {
        observePowerSources()
        fetchBattery()
    }

    /// Battery and charger changes arrive as IOKit notifications, so nothing polls
    /// in the background. CPU/RAM are sampled only while a view that shows them is visible.
    func beginLiveStats() {
        liveStatsClients += 1
        guard liveStatsClients == 1 else { return }
        timer = Timer.publish(every: 2, tolerance: 0.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                Task { [weak self] in await self?.update() }
            }
        Task { await update() }
    }

    func endLiveStats() {
        liveStatsClients = max(0, liveStatsClients - 1)
        guard liveStatsClients == 0 else { return }
        timer?.cancel()
        timer = nil
    }

    private func observePowerSources() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let service = Unmanaged<SystemStatsService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.fetchBattery() }
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        powerSourceRunLoopSource = source
    }

    private func update() async {
        cpuUsage = await getCPUUsage()
        memUsage = getMemoryUsage()
        fetchBattery()
    }

    // MARK: - CPU
    private func getCPUUsage() async -> Double {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var info = host_cpu_load_info()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        let user = info.cpu_ticks.0
        let sys  = info.cpu_ticks.1
        let idle = info.cpu_ticks.2

        let dUser = Double(user &- prevCPU.user)
        let dSys  = Double(sys  &- prevCPU.sys)
        let dIdle = Double(idle &- prevCPU.idle)
        let total = dUser + dSys + dIdle

        prevCPU = (user, sys, idle)
        guard total > 0 else { return 0 }
        return ((dUser + dSys) / total) * 100
    }

    // MARK: - Memory
    private func getMemoryUsage() -> Double {
        var stats = vm_statistics64()
        var count = UInt32(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        let pageSize = UInt64(vm_page_size)
        let used = (UInt64(stats.active_count) + UInt64(stats.wire_count)) * pageSize
        var totalMem: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &totalMem, &size, nil, 0)
        guard totalMem > 0 else { return 0 }
        return Double(used) / Double(totalMem) * 100
    }

    // MARK: - Battery (IOKit Power Sources)
    private func fetchBattery() {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            batteryPercent = nil
            isCharging = false
            isConnectedToPower = false
            hasReadInitialPowerState = true
            return
        }

        var nextBatteryPercent: Int?
        var nextIsCharging = false
        var nextIsConnectedToPower = false
        var minutesToFull: Int?
        for source in sources {
            if let info = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any] {
                if let pct = info[kIOPSCurrentCapacityKey] as? Int {
                    nextBatteryPercent = pct
                }
                nextIsCharging = (info[kIOPSIsChargingKey] as? Bool) ?? false
                nextIsConnectedToPower = (info[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
                minutesToFull = info[kIOPSTimeToFullChargeKey] as? Int
            }
        }

        let justConnectedToPower = hasReadInitialPowerState && nextIsConnectedToPower && !isConnectedToPower
        let justStartedCharging = hasReadInitialPowerState && nextIsCharging && !isCharging
        batteryPercent = nextBatteryPercent
        isCharging = nextIsCharging
        isConnectedToPower = nextIsConnectedToPower
        hasReadInitialPowerState = true

        if justConnectedToPower || justStartedCharging {
            HUDService.shared.showChargingHUD(
                batteryPercent: nextBatteryPercent ?? 100,
                isCharging: nextIsCharging,
                minutesToFull: minutesToFull
            )
        }
    }
}
