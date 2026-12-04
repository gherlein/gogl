// Package version holds the release version. version/VERSION is the single
// source of truth: it is embedded here so every build reports it, including
// one installed straight from the module path with no release tooling, and
// `make release` refuses to publish unless HEAD carries the matching vX.Y.Z
// tag.
package version

import (
	_ "embed"
	"strings"
)

//go:embed VERSION
var versionFile string

// Version is the release version, X.Y.Z with no "v" prefix.
var Version = strings.TrimSpace(versionFile)
