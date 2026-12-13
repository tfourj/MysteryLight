package mlcore

import (
	"encoding/json"
	"errors"
	"strings"
)

// keystoreAddress reads the address field of a keystore JSON without decrypting it.
func keystoreAddress(keystoreJSON []byte) (string, error) {
	var k struct {
		Address string `json:"address"`
	}
	if err := json.Unmarshal(keystoreJSON, &k); err != nil {
		return "", err
	}
	if k.Address == "" {
		return "", errors.New("keystore has no address")
	}
	return "0x" + strings.TrimPrefix(strings.ToLower(k.Address), "0x"), nil
}
