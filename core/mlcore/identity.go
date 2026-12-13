package mlcore

import (
	"errors"
	"fmt"

	"github.com/ethereum/go-ethereum/accounts/keystore"
)

// Identity is an unlocked Mysterium identity.
type Identity struct {
	Address            string
	ChannelAddress     string
	RegistrationStatus string
}

// ImportIdentity imports a keystore JSON encrypted with passphrase and stores it encrypted
// with newPassphrase. An identity that is already present is returned without decrypting
// the keystore again, so the passphrase is only needed the first time.
func (n *Node) ImportIdentity(keystoreJSON []byte, passphrase, newPassphrase string) (string, error) {
	if address, err := keystoreAddress(keystoreJSON); err == nil && n.identityManager.HasIdentity(address) {
		return address, nil
	}

	id, err := n.identityMover.Import(keystoreJSON, passphrase, newPassphrase)
	if err == nil {
		return id.Address, nil
	}
	if !errors.Is(err, keystore.ErrAccountAlreadyExists) {
		return "", err
	}

	address, addrErr := keystoreAddress(keystoreJSON)
	if addrErr != nil {
		return "", err
	}
	return address, nil
}

// ExportIdentity returns the identity as keystore JSON encrypted with newPassphrase.
func (n *Node) ExportIdentity(address, passphrase, newPassphrase string) ([]byte, error) {
	return n.identityMover.Export(address, passphrase, newPassphrase)
}

// UseIdentity unlocks the identity at address, or creates one when address is empty and none exists.
func (n *Node) UseIdentity(address, passphrase string) (*Identity, error) {
	id, err := n.identitySelector.UseOrCreate(address, passphrase, n.chainID)
	if err != nil {
		return nil, fmt.Errorf("could not unlock identity: %w", err)
	}

	channel, err := n.channels.GetActiveChannelAddress(n.chainID, id.ToCommonAddress())
	if err != nil {
		return nil, fmt.Errorf("could not get channel address: %w", err)
	}

	status, err := n.identityRegistry.GetRegistrationStatus(n.chainID, id)
	if err != nil {
		return nil, fmt.Errorf("could not get registration status: %w", err)
	}

	return &Identity{
		Address:            id.Address,
		ChannelAddress:     channel.Hex(),
		RegistrationStatus: status.String(),
	}, nil
}
