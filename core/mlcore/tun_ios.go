//go:build ios

package mlcore

import (
	"errors"
	"fmt"
	"os"
	"strings"

	"golang.org/x/sys/unix"
	"golang.zx2c4.com/wireguard/tun"
)

const (
	sysprotoControl = 2
	utunOptIfname   = 2
)

// openTunDevice finds the utun socket that NetworkExtension opened for this provider,
// the same way WireGuardKit does, and wraps a duplicate of it.
// The MTU comes from the tunnel network settings: the sandbox does not allow setting it here.
func openTunDevice() (tun.Device, error) {
	fd, err := findTunFD()
	if err != nil {
		return nil, err
	}

	dup, err := unix.Dup(fd)
	if err != nil {
		return nil, fmt.Errorf("could not dup utun fd: %w", err)
	}
	if err := unix.SetNonblock(dup, true); err != nil {
		unix.Close(dup)
		return nil, fmt.Errorf("could not set utun fd non-blocking: %w", err)
	}

	return tun.CreateTUNFromFile(os.NewFile(uintptr(dup), "/dev/tun"), 0)
}

func findTunFD() (int, error) {
	for fd := 0; fd < 1024; fd++ {
		name, err := unix.GetsockoptString(fd, sysprotoControl, utunOptIfname)
		if err == nil && strings.HasPrefix(name, "utun") {
			return fd, nil
		}
	}
	return -1, errors.New("utun fd not found")
}
