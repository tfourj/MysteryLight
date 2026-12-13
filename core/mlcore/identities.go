package mlcore

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
)

// Identities returns the addresses of all identities in the keystore as a JSON array.
func (n *Node) Identities() ([]byte, error) {
	addresses := []string{}
	for _, id := range n.identityManager.GetIdentities() {
		addresses = append(addresses, strings.ToLower(id.Address))
	}
	return json.Marshal(addresses)
}

// CreateNewIdentity adds a new identity encrypted with passphrase, even when others exist,
// and returns its address.
func (n *Node) CreateNewIdentity(passphrase string) (string, error) {
	id, err := n.identityManager.CreateNewIdentity(passphrase)
	if err != nil {
		return "", err
	}
	return strings.ToLower(id.Address), nil
}

// RemoveIdentity deletes the keystore file of the identity at address.
func (n *Node) RemoveIdentity(address string) error {
	entries, err := os.ReadDir(n.keystoreDir)
	if err != nil {
		return err
	}
	removed := false
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		path := filepath.Join(n.keystoreDir, entry.Name())
		data, err := os.ReadFile(path)
		if err != nil {
			continue
		}
		if found, err := keystoreAddress(data); err == nil && strings.EqualFold(found, address) {
			if err := os.Remove(path); err != nil {
				return err
			}
			removed = true
		}
	}
	if !removed {
		return errors.New("identity not found")
	}
	return nil
}
