package mlcore

import (
	"fmt"
	"os"
	"path/filepath"

	"github.com/mysteriumnetwork/node/config"
)

const userConfigFilename = "user-config.toml"

func loadUserConfig(dataDir string) error {
	if err := os.MkdirAll(dataDir, 0o700); err != nil {
		return fmt.Errorf("could not create data dir: %w", err)
	}

	path := filepath.Join(dataDir, userConfigFilename)
	if _, err := os.Stat(path); os.IsNotExist(err) {
		f, err := os.Create(path)
		if err != nil {
			return fmt.Errorf("could not create user config: %w", err)
		}
		f.Close()
	}

	return config.Current.LoadUserConfig(path)
}

// SetUserConfig stores a node config value, such as a price limit, in the user config file.
func SetUserConfig(key, value string) error {
	config.Current.SetUser(key, value)
	return config.Current.SaveUserConfig()
}
