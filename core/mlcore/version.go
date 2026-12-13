package mlcore

import "github.com/mysteriumnetwork/node/metadata"

// NodeVersion returns the version of the Mysterium node the core is built from.
func NodeVersion() string {
	return metadata.VersionAsString()
}
