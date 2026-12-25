// Package mlcore is the MysteryLight binding over the Mysterium node, built with gomobile.
// It is a trimmed iOS port of github.com/mysteriumnetwork/node/mobile/mysterium.
package mlcore

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/rs/zerolog"

	"github.com/mysteriumnetwork/node/cmd"
	"github.com/mysteriumnetwork/node/config"
	"github.com/mysteriumnetwork/node/core/connection"
	"github.com/mysteriumnetwork/node/core/connection/connectionstate"
	"github.com/mysteriumnetwork/node/core/discovery/proposal"
	"github.com/mysteriumnetwork/node/core/node"
	"github.com/mysteriumnetwork/node/core/state"
	"github.com/mysteriumnetwork/node/eventbus"
	"github.com/mysteriumnetwork/node/identity"
	"github.com/mysteriumnetwork/node/identity/registry"
	"github.com/mysteriumnetwork/node/identity/selector"
	"github.com/mysteriumnetwork/node/logconfig"
	"github.com/mysteriumnetwork/node/metadata"
	"github.com/mysteriumnetwork/node/services/wireguard"
	wireguard_connection "github.com/mysteriumnetwork/node/services/wireguard/connection"
	"github.com/mysteriumnetwork/node/session/pingpong"
	pingpongEvent "github.com/mysteriumnetwork/node/session/pingpong/event"
	paymentClient "github.com/mysteriumnetwork/payments/client"
	"github.com/mysteriumnetwork/payments/crypto"
	"github.com/mysteriumnetwork/payments/units"
)

type proposalRepository interface {
	Proposals(filter *proposal.Filter) ([]proposal.PricedServiceProposal, error)
}

// Options configures a node. Zero values mean mainnet, info logging and a keystore in the data dir.
// KeystoreDir lets the app and the tunnel share identities.
type Options struct {
	Network     string
	LogLevel    string
	KeystoreDir string
}

// NewOptions returns default options.
func NewOptions() *Options {
	return &Options{Network: string(config.Mainnet), LogLevel: "info"}
}

// Node is a Mysterium consumer node.
type Node struct {
	di                *cmd.Dependencies
	stateKeeper       *state.Keeper
	connectionManager connection.MultiManager
	identitySelector  selector.Handler
	identityManager   identity.Manager
	identityMover     *identity.Mover
	identityRegistry  registry.IdentityRegistry
	transactor        *registry.Transactor
	channels          *paymentClient.MultiChainAddressProvider
	balanceTracker    *pingpong.ConsumerBalanceTracker
	proposals         proposalRepository
	eventBus          eventbus.EventBus
	chainID           int64
	keystoreDir       string
	pilvytisURL       string
}

// NewNode bootstraps a node with its data in dataDir/.mysterium.
// When tunnel is not nil, WireGuard connections run on the tunnel it describes.
func NewNode(dataDir string, opts *Options, tunnel TunnelSetup) (*Node, error) {
	if dataDir == "" {
		return nil, errors.New("data dir is required")
	}
	if opts == nil {
		opts = NewOptions()
	}

	network, err := config.ParseBlockchainNetwork(opts.Network)
	if err != nil {
		network = config.Mainnet
	}
	definition := metadata.MainnetDefinition
	if network == config.Testnet {
		definition = metadata.TestnetDefinition
	}

	nodeDir := filepath.Join(dataDir, ".mysterium")
	keystoreDir := opts.KeystoreDir
	if keystoreDir == "" {
		keystoreDir = filepath.Join(nodeDir, "keystore")
	}
	if err := loadUserConfig(nodeDir); err != nil {
		return nil, err
	}

	config.Current.SetDefault(config.FlagChainID.Name, definition.DefaultChainID)
	config.Current.SetDefault(config.FlagKeepConnectedOnFail.Name, true)
	config.Current.SetDefault(config.FlagAutoReconnect.Name, "true")
	config.Current.SetDefault(config.FlagPriceDropDisconnect.Name, config.FlagPriceDropDisconnect.Value)
	config.Current.SetDefault(config.FlagPriceDropDisconnectPercent.Name, config.FlagPriceDropDisconnectPercent.Value)
	config.Current.SetDefault(config.FlagPriceDropDisconnectInterval.Name, config.FlagPriceDropDisconnectInterval.Value)
	config.Current.SetDefault(config.FlagDefaultCurrency.Name, metadata.DefaultNetwork.DefaultCurrency)
	config.Current.SetDefault(config.FlagSTUNservers.Name, []string{"stun.l.google.com:19302", "stun1.l.google.com:19302"})
	config.Current.SetDefault(config.FlagUDPListenPorts.Name, "10000:60000")
	config.Current.SetDefault(config.FlagStatsReportInterval.Name, time.Second)
	config.Current.SetDefaultsByNetwork(network)

	// The extension's own sockets never go through its tunnel, so the node must not check its
	// public IP after connecting (it would always report IPNotChanged to the provider) or reset
	// HTTP clients on tunnel changes. DVPN mode skips both.
	if tunnel != nil {
		config.Current.SetDefault(config.FlagDVPNMode.Name, true)
	}

	// Node log files from before SetLogCallback.
	if old, err := filepath.Glob(filepath.Join(nodeDir, "mysterium-node*")); err == nil {
		for _, file := range old {
			_ = os.Remove(file)
		}
	}

	logLevel, err := zerolog.ParseLevel(strings.ToLower(opts.LogLevel))
	if err != nil {
		logLevel = zerolog.InfoLevel
	}

	nodeOptions := node.Options{
		Mobile:   true,
		Consumer: true,
		// No file path: logs go to the SetLogCallback logger, which the node then keeps.
		LogOptions: logconfig.LogOptions{
			LogLevel: logLevel,
		},
		Directories: node.OptionsDirectory{
			Data:     nodeDir,
			Storage:  filepath.Join(nodeDir, "db"),
			Keystore: keystoreDir,
			Runtime:  dataDir,
		},
		SwarmDialerDNSHeadstart: 1500 * time.Millisecond,
		Keystore:                node.OptionsKeystore{UseLightweight: true},
		FeedbackURL:             "https://feedback.mysterium.network",
		OptionsNetwork: node.OptionsNetwork{
			Network:          network,
			DiscoveryAddress: definition.DiscoveryAddress,
			BrokerAddresses:  definition.BrokerAddresses,
			EtherClientRPCL1: definition.Chain1.EtherClientRPC,
			EtherClientRPCL2: definition.Chain2.EtherClientRPC,
			ChainID:          definition.DefaultChainID,
			DNSMap: map[string][]string{
				"location.mysterium.network": {"51.158.129.204"},
				"quality.mysterium.network":  {"51.158.129.204"},
			},
		},
		Quality: node.OptionsQuality{
			Type:    node.QualityTypeMORQA,
			Address: "https://quality.mysterium.network/api/v3",
		},
		Discovery: node.OptionsDiscovery{
			Types:   []node.DiscoveryType{node.DiscoveryTypeAPI},
			Address: definition.DiscoveryAddress,
		},
		Location: node.OptionsLocation{
			Type:          node.LocationTypeOracle,
			Address:       "https://location.mysterium.network/api/v1/location",
			IPDetectorURL: "https://location.mysterium.network/api/v1/location",
		},
		Transactor: node.OptionsTransactor{
			TransactorEndpointAddress:       definition.TransactorAddress,
			ProviderMaxRegistrationAttempts: 10,
			TransactorFeesValidTime:         30 * time.Second,
		},
		Affiliator: node.OptionsAffiliator{AffiliatorEndpointAddress: definition.AffiliatorAddress},
		Payments: node.OptionsPayments{
			MaxAllowedPaymentPercentile:    1500,
			BCTimeout:                      30 * time.Second,
			SettlementTimeout:              2 * time.Hour,
			HermesStatusRecheckInterval:    2 * time.Hour,
			BalanceFastPollInterval:        30 * time.Second,
			BalanceFastPollTimeout:         3 * time.Minute,
			BalanceLongPollInterval:        time.Hour,
			RegistryTransactorPollInterval: 20 * time.Second,
			RegistryTransactorPollTimeout:  20 * time.Minute,
		},
		Chains: node.OptionsChains{
			Chain1: chainDefinition(definition.Chain1, definition.Chain2),
			Chain2: chainDefinition(definition.Chain2, definition.Chain2),
		},
		PilvytisAddress: definition.PilvytisAddress,
		ObserverAddress: definition.ObserverAddress,
	}

	var di cmd.Dependencies
	if err := di.Bootstrap(nodeOptions); err != nil {
		return nil, fmt.Errorf("could not bootstrap node: %w", err)
	}

	n := &Node{
		di:                &di,
		stateKeeper:       di.StateKeeper,
		connectionManager: di.MultiConnectionManager,
		identitySelector:  di.IdentitySelector,
		identityManager:   di.IdentityManager,
		identityMover:     di.IdentityMover,
		identityRegistry:  di.IdentityRegistry,
		transactor:        di.Transactor,
		channels:          di.AddressProvider,
		balanceTracker:    di.ConsumerBalanceTracker,
		proposals:         di.ProposalRepository,
		eventBus:          di.EventBus,
		chainID:           definition.DefaultChainID,
		keystoreDir:       keystoreDir,
		pilvytisURL:       definition.PilvytisAddress,
	}

	if tunnel != nil {
		wireguard.Bootstrap()
		di.ConnectionRegistry.Register(wireguard.ServiceType, func() (connection.Connection, error) {
			return newWireGuardConnection(newWireguardDevice(tunnel), di.IPResolver, wireguard_connection.NewHandshakeWaiter())
		})
	}

	return n, nil
}

// The mobile node uses the chain 2 contracts on both chains, as Android does.
func chainDefinition(chain, contracts metadata.ChainDefinition) metadata.ChainDefinition {
	return metadata.ChainDefinition{
		RegistryAddress:    contracts.RegistryAddress,
		HermesID:           contracts.HermesID,
		ChannelImplAddress: contracts.ChannelImplAddress,
		MystAddress:        contracts.MystAddress,
		ChainID:            chain.ChainID,
	}
}

// Shutdown stops the node.
func (n *Node) Shutdown() error {
	return n.di.Shutdown()
}

// ConnectRequest selects what to connect to.
// Providers is a comma separated list of provider IDs. Empty means best available in Country.
// DNSOption is "auto", "provider" or "system".
type ConnectRequest struct {
	IdentityAddress string
	Providers       string
	Country         string
	IPType          string
	DNSOption       string
}

// Connect error codes, as used by the Android app.
const (
	ErrorInsufficientBalance = "InsufficientBalance"
	ErrorUnknown             = "Unknown"
)

// ConnectResult is empty on success.
type ConnectResult struct {
	ErrorCode    string
	ErrorMessage string
}

// Connect starts a WireGuard session and blocks until it is up or failed.
func (n *Node) Connect(req *ConnectRequest) *ConnectResult {
	var providers []string
	if req.Providers != "" {
		providers = strings.Split(req.Providers, ",")
	}

	filter := &proposal.Filter{
		ServiceType:        wireguard.ServiceType,
		LocationCountry:    req.Country,
		ProviderIDs:        providers,
		IPType:             req.IPType,
		ExcludeUnsupported: true,
	}
	lookup := connection.FilteredProposals(filter, "quality", n.proposals)

	dns := connection.DNSOptionAuto
	if req.DNSOption != "" {
		opt, err := connection.NewDNSOption(req.DNSOption)
		if err != nil {
			return &ConnectResult{ErrorCode: ErrorUnknown, ErrorMessage: err.Error()}
		}
		dns = opt
	}

	hermes, err := n.channels.GetActiveHermes(n.chainID)
	if err != nil {
		return &ConnectResult{ErrorCode: ErrorUnknown, ErrorMessage: err.Error()}
	}

	err = n.connectionManager.Connect(identity.FromAddress(req.IdentityAddress), hermes, lookup, connection.ConnectParams{DNS: dns})
	if err != nil {
		if errors.Is(err, connection.ErrInsufficientBalance) {
			return &ConnectResult{ErrorCode: ErrorInsufficientBalance, ErrorMessage: err.Error()}
		}
		return &ConnectResult{ErrorCode: ErrorUnknown, ErrorMessage: err.Error()}
	}
	return &ConnectResult{}
}

// Disconnect ends the current session.
func (n *Node) Disconnect() error {
	return n.connectionManager.Disconnect(0)
}

// Status describes the current session.
type Status struct {
	State        string
	ProviderID   string
	Country      string
	IPType       string
	PricePerGiB  float64
	PricePerHour float64
}

// Status returns the current connection state.
func (n *Node) Status() *Status {
	s := n.connectionManager.Status(0)
	out := &Status{
		State:      string(s.State),
		ProviderID: s.Proposal.ProviderID,
		Country:    s.Proposal.Location.Country,
		IPType:     s.Proposal.Location.IPType,
	}
	if s.Proposal.Price.PricePerGiB != nil {
		out.PricePerGiB = crypto.BigMystToFloat(s.Proposal.Price.PricePerGiB)
	}
	if s.Proposal.Price.PricePerHour != nil {
		out.PricePerHour = crypto.BigMystToFloat(s.Proposal.Price.PricePerHour)
	}
	return out
}

// StatusCallback receives connection state changes.
type StatusCallback interface {
	OnStatus(state string)
}

// StatisticsCallback receives session statistics about once a second.
type StatisticsCallback interface {
	OnStatistics(seconds int64, bytesReceived int64, bytesSent int64, spent float64)
}

// OnStatus registers a state callback.
func (n *Node) OnStatus(cb StatusCallback) {
	_ = n.eventBus.SubscribeAsync(connectionstate.AppTopicConnectionState, func(e connectionstate.AppEventConnectionState) {
		cb.OnStatus(string(e.State))
	})
}

// OnStatistics registers a statistics callback. Spent is the session's total from its last paid
// invoice, tracked here from the invoice events: the state keeper's copy can come from another
// connection entry and stay at zero.
func (n *Node) OnStatistics(cb StatisticsCallback) {
	var (
		lock         sync.Mutex
		spentSession string
		spent        float64
	)
	_ = n.eventBus.SubscribeAsync(pingpongEvent.AppTopicInvoicePaid, func(e pingpongEvent.AppEventInvoicePaid) {
		if e.Invoice.AgreementTotal == nil {
			return
		}
		lock.Lock()
		spentSession = e.SessionID
		spent = units.BigIntWeiToFloatEth(e.Invoice.AgreementTotal)
		lock.Unlock()
	})
	_ = n.eventBus.SubscribeAsync(connectionstate.AppTopicConnectionStatistics, func(e connectionstate.AppEventConnectionStatistics) {
		lock.Lock()
		var total float64
		if spentSession == string(e.SessionInfo.SessionID) {
			total = spent
		}
		lock.Unlock()
		cb.OnStatistics(int64(e.SessionInfo.Duration().Seconds()), int64(e.Stats.BytesReceived), int64(e.Stats.BytesSent), total)
	})
}

// Balance returns the cached MYST balance of an identity.
func (n *Node) Balance(address string) float64 {
	return crypto.BigMystToFloat(n.balanceTracker.GetBalance(n.chainID, identity.FromAddress(address)))
}

// RefreshBalance fetches the balance from Hermes and returns it. It fails when no balance was
// ever loaded for the identity, since the tracker then reports a failed fetch as zero.
func (n *Node) RefreshBalance(address string) (float64, error) {
	id := identity.FromAddress(address)
	balance := n.balanceTracker.ForceBalanceUpdateCached(n.chainID, id)
	if !n.balanceTracker.HasBalance(n.chainID, id) {
		return 0, errors.New("balance unavailable")
	}
	return crypto.BigMystToFloat(balance), nil
}
