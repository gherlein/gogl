package conn

import (
	"fmt"
	"io"
	"runtime/debug"

	"github.com/gherlein/gogl/version"
)

// Version is the release version, embedded from version/VERSION so that make, a
// module install and GoReleaser all report the same X.Y.Z without ldflags.
//
// It exists because two separate confusions this week came from a stale binary in
// ~/bin shadowing a fresh one in ./bin, each diagnosed by comparing `strings` output
// against source. One command should answer "which build am I running".
var Version = version.Version

// PrintVersion writes the build identity.
//
// The revision comes from the VCS stamp the Go toolchain embeds in builds from a
// repository. If Version is empty, the module version from build info is used instead.
func PrintVersion(w io.Writer, program string) {
	version := Version
	revision, modified := "", false

	if info, ok := debug.ReadBuildInfo(); ok {
		if version == "" && info.Main.Version != "" && info.Main.Version != "(devel)" {
			version = info.Main.Version
		}
		for _, setting := range info.Settings {
			switch setting.Key {
			case "vcs.revision":
				revision = setting.Value
			case "vcs.modified":
				modified = setting.Value == "true"
			}
		}
	}
	if version == "" {
		version = "devel"
	}

	fmt.Fprintf(w, "%s %s", program, version)
	if revision != "" {
		short := revision
		if len(short) > 12 {
			short = short[:12]
		}
		fmt.Fprintf(w, " (%s", short)
		if modified {
			fmt.Fprint(w, ", dirty")
		}
		fmt.Fprint(w, ")")
	}
	fmt.Fprintln(w)
}
