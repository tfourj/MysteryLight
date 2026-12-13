package mlcore

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"strings"
	"sync"
	"time"

	"github.com/rs/zerolog/log"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"

	"github.com/mysteriumnetwork/node/core/connection"
	"github.com/mysteriumnetwork/node/core/connection/connectionstate"
	"github.com/mysteriumnetwork/node/core/ip"
	"github.com/mysteriumnetwork/node/services/wireguard"
	wireguard_connection "github.com/mysteriumnetwork/node/services/wireguard/connection"
	"github.com/mysteriumnetwork/node/services/wireguard/endpoint/userspace"
	"github.com/mysteriumnetwork/node/services/wireguard/key"
	"github.com/mysteriumnetwork/node/services/wireguard/wgcfg"
)

const (
	tunnelMTU        = 1280
	handshakeTimeout = time.Minute
)

// TunnelSetup is implemented by the packet tunnel provider. The node calls NewTunnel, then the
// Add and Set methods, then Establish, which applies the settings to the system tunnel.
// Sockets opened in the extension bypass the tunnel, so nothing needs protecting.
type TunnelSetup interface {
	NewTunnel()
	AddAddress(ip string, prefixLen int)
	AddRoute(ip string, prefixLen int)
	AddDNS(ip string)
	SetMTU(mtu int)
	Establish() error
}

type wireguardDevice interface {
	Start(privateKey string, config wireguard.ServiceConfig, dns connection.DNSOption) error
	Stop()
	Stats() (wgcfg.Stats, error)
}

type wireguardConnection struct {
	closeOnce        sync.Once
	done             chan struct{}
	stateCh          chan connectionstate.State
	privateKey       string
	device           wireguardDevice
	ipResolver       ip.Resolver
	handshakeWaiter  wireguard_connection.HandshakeWaiter
	providerTunnelIP net.IP
}

var (
	_ connection.Connection             = &wireguardConnection{}
	_ connection.ProviderTunnelIPSource = &wireguardConnection{}
)

func newWireGuardConnection(device wireguardDevice, ipResolver ip.Resolver, waiter wireguard_connection.HandshakeWaiter) (connection.Connection, error) {
	privateKey, err := key.GeneratePrivateKey()
	if err != nil {
		return nil, err
	}
	return &wireguardConnection{
		done:            make(chan struct{}),
		stateCh:         make(chan connectionstate.State, 100),
		device:          device,
		privateKey:      privateKey,
		ipResolver:      ipResolver,
		handshakeWaiter: waiter,
	}, nil
}

func (c *wireguardConnection) State() <-chan connectionstate.State {
	return c.stateCh
}

func (c *wireguardConnection) ProviderTunnelIP() string {
	if c.providerTunnelIP == nil {
		return ""
	}
	return c.providerTunnelIP.String()
}

func (c *wireguardConnection) Statistics() (connectionstate.Statistics, error) {
	stats, err := c.device.Stats()
	if err != nil {
		return connectionstate.Statistics{}, err
	}
	return connectionstate.Statistics{
		At:            time.Now(),
		BytesSent:     stats.BytesSent,
		BytesReceived: stats.BytesReceived,
	}, nil
}

func (c *wireguardConnection) Reconnect(ctx context.Context, options connection.ConnectOptions) error {
	return c.Start(ctx, options)
}

func (c *wireguardConnection) Start(ctx context.Context, options connection.ConnectOptions) (err error) {
	var config wireguard.ServiceConfig
	if err = json.Unmarshal(options.SessionConfig, &config); err != nil {
		return fmt.Errorf("could not parse wireguard session config: %w", err)
	}

	c.providerTunnelIP = config.ProviderTunnelIP()
	c.stateCh <- connectionstate.Connecting

	defer func() {
		if err != nil {
			c.Stop()
		}
	}()

	if options.ProviderNATConn != nil {
		options.ProviderNATConn.Close()
		config.LocalPort = options.ProviderNATConn.LocalAddr().(*net.UDPAddr).Port
		config.Provider.Endpoint.Port = options.ProviderNATConn.RemoteAddr().(*net.UDPAddr).Port
	}

	if err = c.device.Start(c.privateKey, config, options.Params.DNS); err != nil {
		return fmt.Errorf("could not start device: %w", err)
	}

	if err = c.handshakeWaiter.Wait(ctx, c.device.Stats, handshakeTimeout, c.done); err != nil {
		return fmt.Errorf("failed to handshake: %w", err)
	}

	log.Info().Msg("WireGuard handshake done")
	c.stateCh <- connectionstate.Connected
	return nil
}

func (c *wireguardConnection) Stop() {
	c.closeOnce.Do(func() {
		c.stateCh <- connectionstate.Disconnecting
		c.device.Stop()
		c.stateCh <- connectionstate.NotConnected
		close(c.stateCh)
		close(c.done)
	})
}

func (c *wireguardConnection) GetConfig() (connection.ConsumerConfig, error) {
	publicKey, err := key.PrivateKeyToPublicKey(c.privateKey)
	if err != nil {
		return nil, fmt.Errorf("could not get public key: %w", err)
	}
	return wireguard.ConsumerConfig{PublicKey: publicKey}, nil
}

type tunnelDevice struct {
	setup  TunnelSetup
	device *device.Device
}

func newWireguardDevice(setup TunnelSetup) wireguardDevice {
	return &tunnelDevice{setup: setup}
}

func (w *tunnelDevice) Start(privateKey string, config wireguard.ServiceConfig, dns connection.DNSOption) error {
	if err := w.configureTunnel(config, dns); err != nil {
		return fmt.Errorf("could not configure tunnel: %w", err)
	}

	tunDevice, err := openTunDevice(tunnelMTU)
	if err != nil {
		return fmt.Errorf("could not open tun device: %w", err)
	}

	old := w.device
	defer func() {
		if old != nil {
			old.Close()
		}
	}()

	w.device = device.NewDevice(tunDevice, conn.NewStdNetBind(), device.NewLogger(device.LogLevelError, "[wg] "))
	if err := applyConfig(w.device, privateKey, config); err != nil {
		return fmt.Errorf("could not apply wireguard config: %w", err)
	}
	return w.device.Up()
}

func (w *tunnelDevice) configureTunnel(config wireguard.ServiceConfig, dns connection.DNSOption) error {
	prefixLen, _ := config.Consumer.IPAddress.Mask.Size()

	w.setup.NewTunnel()
	w.setup.AddAddress(config.Consumer.IPAddress.IP.String(), prefixLen)
	w.setup.SetMTU(tunnelMTU)

	dnsIPs, err := dns.ResolveIPs(config.Consumer.DNSIPs)
	if err != nil {
		return err
	}
	for _, dnsIP := range dnsIPs {
		w.setup.AddDNS(dnsIP)
	}

	w.setup.AddRoute("0.0.0.0", 0)
	return w.setup.Establish()
}

func (w *tunnelDevice) Stop() {
	if w.device != nil {
		w.device.Close()
		w.device = nil
	}
}

func (w *tunnelDevice) Stats() (wgcfg.Stats, error) {
	if w.device == nil {
		return wgcfg.Stats{}, errors.New("device is not started")
	}
	state, err := userspace.ParseUserspaceDevice(w.device.IpcGetOperation)
	if err != nil {
		return wgcfg.Stats{}, fmt.Errorf("could not read device state: %w", err)
	}
	return userspace.ParseDevicePeerStats(state)
}

func applyConfig(dev *device.Device, privateKey string, config wireguard.ServiceConfig) error {
	deviceConfig := wgcfg.DeviceConfig{
		PrivateKey: privateKey,
		ListenPort: config.LocalPort,
		Peer: wgcfg.Peer{
			Endpoint:               &config.Provider.Endpoint,
			PublicKey:              config.Provider.PublicKey,
			KeepAlivePeriodSeconds: 18,
			AllowedIPs:             []string{"0.0.0.0/1", "128.0.0.0/1"},
		},
		ReplacePeers: true,
	}
	return dev.IpcSetOperation(bufio.NewReader(strings.NewReader(deviceConfig.Encode())))
}
