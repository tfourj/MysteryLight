//go:build !ios

package mlcore

import (
	"errors"

	"golang.zx2c4.com/wireguard/tun"
)

func openTunDevice(_ int) (tun.Device, error) {
	return nil, errors.New("tun device is only available on ios")
}
