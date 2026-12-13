package mlcore

import (
	"runtime"
	"runtime/debug"
	"time"
)

// ConfigureMemory sets a soft Go heap limit and GC percent. Call it before NewNode.
// The packet tunnel extension is killed by iOS at about 50 MB, so the tunnel uses tight values.
func ConfigureMemory(limitMB int, gcPercent int) {
	if limitMB > 0 {
		debug.SetMemoryLimit(int64(limitMB) << 20)
	}
	if gcPercent > 0 {
		debug.SetGCPercent(gcPercent)
	}
}

// FreeMemory forces a GC and returns freed pages to the OS.
func FreeMemory() {
	debug.FreeOSMemory()
}

// MemoryStats is a snapshot of the Go runtime memory, in bytes.
type MemoryStats struct {
	HeapAlloc   int64
	HeapInuse   int64
	HeapSys     int64
	StackInuse  int64
	Sys         int64
	NumGC       int64
	Goroutines  int64
	CollectedAt int64
}

// ReadMemoryStats returns Go runtime memory numbers.
func ReadMemoryStats() *MemoryStats {
	var m runtime.MemStats
	runtime.ReadMemStats(&m)
	return &MemoryStats{
		HeapAlloc:   int64(m.HeapAlloc),
		HeapInuse:   int64(m.HeapInuse),
		HeapSys:     int64(m.HeapSys),
		StackInuse:  int64(m.StackInuse),
		Sys:         int64(m.Sys),
		NumGC:       int64(m.NumGC),
		Goroutines:  int64(runtime.NumGoroutine()),
		CollectedAt: time.Now().Unix(),
	}
}
