import Darwin
import Foundation
import MysteriumCore

/// Reads the extension's memory footprint, the number iOS uses to kill the extension at about 50 MB.
enum MemoryMonitor {
    static func footprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }

    static func sample(peak: Int64) -> TunnelMemory {
        let current = footprint()
        var memory = TunnelMemory(footprint: current, peakFootprint: max(peak, current))
        if let go = MlcoreReadMemoryStats() {
            memory.goHeapInuse = go.heapInuse
            memory.goSys = go.sys
            memory.goroutines = go.goroutines
            memory.numGC = go.numGC
        }
        return memory
    }
}
