package mlcore

import (
	"encoding/json"
	"fmt"
	"strings"

	"github.com/mysteriumnetwork/node/identity"
	"github.com/mysteriumnetwork/node/pilvytis"
	"github.com/mysteriumnetwork/payments/exchange"
)

// TopUpGateway is a payment gateway and its suggested USD amounts.
type TopUpGateway struct {
	Name       string    `json:"name"`
	Minimum    float64   `json:"minimum"`
	Suggested  []float64 `json:"suggested"`
	Currencies []string  `json:"currencies"`
}

// TopUpOrder is a payment order and the page where it is paid.
type TopUpOrder struct {
	ID          string `json:"id"`
	Status      string `json:"status"`
	Gateway     string `json:"gateway"`
	ReceiveMYST string `json:"receive_myst"`
	PayAmount   string `json:"pay_amount"`
	PayCurrency string `json:"pay_currency"`
	OrderTotal  string `json:"order_total"`
	Currency    string `json:"currency"`
	PaymentURL  string `json:"payment_url"`
}

// TopUpGateways returns the gateways that can top up the balance, as JSON, with amounts in USD.
func (n *Node) TopUpGateways() ([]byte, error) {
	gateways, err := n.di.PilvytisAPI.GetPaymentGateways(exchange.CurrencyUSD)
	if err != nil {
		return nil, fmt.Errorf("could not get payment gateways: %w", err)
	}

	result := make([]TopUpGateway, 0, len(gateways))
	for _, g := range gateways {
		result = append(result, TopUpGateway{
			Name:       g.Name,
			Minimum:    g.OrderOptions.Minimum,
			Suggested:  g.OrderOptions.Suggested,
			Currencies: g.Currencies,
		})
	}
	return json.Marshal(result)
}

// CreateTopUp creates an order for amountUSD paid in payCurrency through gateway, and returns it as JSON.
// country is the payer's ISO country code; when empty the node's original location is used.
func (n *Node) CreateTopUp(address, gateway, amountUSD, payCurrency, country string) ([]byte, error) {
	if country == "" {
		country = n.di.LocationResolver.GetOrigin().Country
	}
	if country == "" {
		return nil, fmt.Errorf("could not tell which country the payment is from")
	}

	callerData, err := json.Marshal(topUpCallerData(gateway))
	if err != nil {
		return nil, err
	}

	order, err := n.di.PilvytisOrderIssuer.CreatePaymentGatewayOrder(pilvytis.GatewayOrderRequest{
		Identity:    identity.FromAddress(address),
		Gateway:     gateway,
		AmountUSD:   amountUSD,
		PayCurrency: payCurrency,
		Country:     strings.ToUpper(country),
		CallerData:  callerData,
	})
	if err != nil {
		return nil, fmt.Errorf("could not create the order: %w", err)
	}
	return json.Marshal(newTopUpOrder(*order))
}

// TopUp returns the order with id as JSON.
func (n *Node) TopUp(address, id string) ([]byte, error) {
	order, err := n.di.PilvytisAPI.GetPaymentGatewayOrder(identity.FromAddress(address), id)
	if err != nil {
		return nil, fmt.Errorf("could not get the order: %w", err)
	}
	return json.Marshal(newTopUpOrder(*order))
}

// topUpCallerData is what the Android app sends to each gateway.
func topUpCallerData(gateway string) map[string]interface{} {
	switch gateway {
	case "coingate":
		return map[string]interface{}{"lightning_network": false}
	default:
		return map[string]interface{}{"country": "US"}
	}
}

func newTopUpOrder(o pilvytis.GatewayOrderResponse) TopUpOrder {
	var data struct {
		CheckoutURL string `json:"checkout_url"`
		PaymentURL  string `json:"payment_url"`
	}
	_ = json.Unmarshal(o.PublicGatewayData, &data)

	url := data.CheckoutURL
	if url == "" {
		url = data.PaymentURL
	}

	return TopUpOrder{
		ID:          o.ID,
		Status:      o.Status.Status(),
		Gateway:     o.GatewayName,
		ReceiveMYST: o.ReceiveMYST,
		PayAmount:   o.PayAmount,
		PayCurrency: o.PayCurrency,
		OrderTotal:  o.OrderTotal,
		Currency:    o.Currency,
		PaymentURL:  url,
	}
}
