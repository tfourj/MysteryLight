package mlcore

import (
	"errors"
	"fmt"
	"strings"

	"github.com/ethereum/go-ethereum/accounts/keystore"
	gethcrypto "github.com/ethereum/go-ethereum/crypto"
	"github.com/google/uuid"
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

// ImportPrivateKey imports a raw secp256k1 private key in hex, with or without 0x, and stores
// it encrypted with newPassphrase.
func (n *Node) ImportPrivateKey(hexKey, newPassphrase string) (string, error) {
	privateKey, err := gethcrypto.HexToECDSA(strings.TrimPrefix(strings.TrimSpace(hexKey), "0x"))
	if err != nil {
		return "", errors.New("not a valid private key")
	}

	id, err := uuid.NewRandom()
	if err != nil {
		return "", err
	}
	key := &keystore.Key{
		Id:         id,
		Address:    gethcrypto.PubkeyToAddress(privateKey.PublicKey),
		PrivateKey: privateKey,
	}

	keystoreJSON, err := keystore.EncryptKey(key, newPassphrase, keystore.LightScryptN, keystore.LightScryptP)
	if err != nil {
		return "", err
	}
	return n.ImportIdentity(keystoreJSON, newPassphrase, newPassphrase)
}
