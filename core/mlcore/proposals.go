package mlcore

import (
	"encoding/json"
	"math/big"

	"github.com/mysteriumnetwork/node/core/discovery/proposal"
	"github.com/mysteriumnetwork/node/services/wireguard"
	"github.com/mysteriumnetwork/payments/crypto"
)

type proposalJSON struct {
	ProviderID   string  `json:"providerId"`
	Country      string  `json:"country"`
	Region       string  `json:"region"`
	City         string  `json:"city"`
	IPType       string  `json:"ipType"`
	ISP          string  `json:"isp"`
	Quality      float64 `json:"quality"`
	Latency      float64 `json:"latency"`
	Bandwidth    float64 `json:"bandwidth"`
	PricePerGiB  float64 `json:"pricePerGiB"`
	PricePerHour float64 `json:"pricePerHour"`
}

// Proposals returns all WireGuard nodes the discovery API knows, as a JSON array.
// Filtering and sorting happen in the app, so one fetch serves every screen.
func (n *Node) Proposals() ([]byte, error) {
	list, err := n.proposals.Proposals(&proposal.Filter{
		ServiceType:        wireguard.ServiceType,
		ExcludeUnsupported: true,
	})
	if err != nil {
		return nil, err
	}

	out := make([]proposalJSON, 0, len(list))
	for _, p := range list {
		out = append(out, proposalJSON{
			ProviderID:   p.ProviderID,
			Country:      p.Location.Country,
			Region:       p.Location.Region,
			City:         p.Location.City,
			IPType:       p.Location.IPType,
			ISP:          p.Location.ISP,
			Quality:      p.Quality.Quality,
			Latency:      p.Quality.Latency,
			Bandwidth:    p.Quality.Bandwidth,
			PricePerGiB:  mystFloat(p.Price.PricePerGiB),
			PricePerHour: mystFloat(p.Price.PricePerHour),
		})
	}
	return json.Marshal(out)
}

func mystFloat(v *big.Int) float64 {
	if v == nil {
		return 0
	}
	return crypto.BigMystToFloat(v)
}
