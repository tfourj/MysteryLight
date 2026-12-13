package mlcore

import (
	"fmt"
	"math/big"

	"github.com/mysteriumnetwork/node/identity"
	"github.com/mysteriumnetwork/payments/crypto"
)

// RegistrationFee returns the MYST fee for registering an identity.
func (n *Node) RegistrationFee() (float64, error) {
	fees, err := n.transactor.FetchRegistrationFees(n.chainID)
	if err != nil {
		return 0, fmt.Errorf("could not get registration fees: %w", err)
	}
	return crypto.BigMystToFloat(fees.Fee), nil
}

// FreeRegistrationEligible reports whether the identity can register without paying the fee.
func (n *Node) FreeRegistrationEligible(address string) (bool, error) {
	return n.transactor.GetFreeRegistrationEligibility(identity.FromAddress(address))
}

// RegisterIdentity starts registration in the background, paying the fee from the channel balance.
// Progress shows up as the registration status of UseIdentity.
func (n *Node) RegisterIdentity(address string) error {
	fees, err := n.transactor.FetchRegistrationFees(n.chainID)
	if err != nil {
		return fmt.Errorf("could not get registration fees: %w", err)
	}
	return n.transactor.RegisterIdentity(address, big.NewInt(0), fees.Fee, "", n.chainID, nil)
}
