.PHONY: all build test run-tests lint prereqs snapshot deb release clean coverage examples examples-clean examples-test utilities utilities-clean install uninstall check-docs hil-test api-docs help

# The single `gogl` binary. The four earlier utilities became importable packages under
# utilities/internal/ -- reservations, netcfg, clients, profile -- so their logic and
# tests survive the move to one command tree. See docs/DESIGN-V2.md.
#
UTILITIES := gogl

# All examples
EXAMPLES := basic list reservations

# Install destination. ~/.local/bin per the XDG user-directory convention: it is on
# PATH by default via systemd and Debian's .profile, and nothing this tool does needs
# root. Override with: make install INSTALL_DIR=/somewhere/else
INSTALL_DIR ?= $(HOME)/.local/bin

# Earlier releases installed to ~/bin. `make uninstall` clears both, because a stale
# binary shadowing a fresh one cost real debugging time twice.
LEGACY_INSTALL_DIR := $(HOME)/bin

GOCMD ?= go
# goreleaser is pinned so every release is built the same way.
GORELEASER_VERSION := v2.18.3
# Releases are tagged and pushed from this branch only.
RELEASE_BRANCH := main
# version/VERSION is the single source of truth: embedded in the binary
# (--version) and checked against the release tag.
TOOL_VERSION = $(shell cat version/VERSION)

.DEFAULT_GOAL := help

all: lint test build

# Build the module (compile-checks the whole tree) and the runnable utilities
# into bin/. Nothing is ever written to the repo root.
build: utilities
	go build ./...

test:
	go test -v -race -cover ./...

# Alias for `test`, for callers that use the run-tests convention.
run-tests: test

lint:
	golangci-lint run ./...

clean: examples-clean utilities-clean
	go clean ./...
	rm -rf coverage.out coverage.html dist

coverage:
	go test -coverprofile=coverage.out ./...
	go tool cover -html=coverage.out -o coverage.html

# === Release ===

# Installs goreleaser if it is missing. go is a base toolchain that needs a
# system-level choice (go.dev), so it is checked, not installed.
prereqs:
	@command -v $(GOCMD) >/dev/null || { echo "$(GOCMD) is required and not installed"; exit 1; }
	@command -v goreleaser >/dev/null || { \
		echo $(GOCMD) install github.com/goreleaser/goreleaser/v2@$(GORELEASER_VERSION); \
		$(GOCMD) install github.com/goreleaser/goreleaser/v2@$(GORELEASER_VERSION) || exit 1; \
		gobin=$$($(GOCMD) env GOBIN); gobin=$${gobin:-$$($(GOCMD) env GOPATH)/bin}; \
		command -v goreleaser >/dev/null || { echo "goreleaser installed to $$gobin, which is not on PATH"; exit 1; }; \
	}

# Everything a release would publish, built into dist/ from the working tree
# (.goreleaser.yaml). A snapshot takes no version from git, so version/VERSION
# is passed in.
snapshot: prereqs
	TOOL_VERSION=$(TOOL_VERSION) goreleaser release --snapshot --clean

deb: snapshot
	ls -l dist/*.deb

# The whole release from a clean, up-to-date $(RELEASE_BRANCH) checkout: tags HEAD
# v<version/VERSION> (reusing that tag only if it already points at HEAD),
# pushes the branch and the tag, then publishes with goreleaser. The version
# is not bumped here: set version/VERSION and commit first. The token
# publishes the release and pushes the formula to gherlein/homebrew-tap. It
# comes from GITHUB_TOKEN if set, else from gh auth token, so a logged-in gh
# is all a release needs; HOMEBREW_TAP_TOKEN overrides it for the tap push
# only. The token lines are silent (@) so it never reaches make's output.
release: prereqs
	@test -z "$$(git status --porcelain)" || { echo "working tree is not clean: commit or stash first"; exit 1; }
	@test "$$(git rev-parse --abbrev-ref HEAD)" = "$(RELEASE_BRANCH)" || { echo "releases are made from $(RELEASE_BRANCH); switch to it first"; exit 1; }
	git fetch --quiet --tags origin $(RELEASE_BRANCH)
	@git merge-base --is-ancestor origin/$(RELEASE_BRANCH) HEAD || { echo "HEAD is behind origin/$(RELEASE_BRANCH): pull first"; exit 1; }
	@tag=v$(TOOL_VERSION); \
	if git rev-parse --quiet --verify "refs/tags/$$tag" >/dev/null; then \
		test "$$(git rev-list -n 1 "$$tag")" = "$$(git rev-parse HEAD)" || { \
			echo "tag $$tag already exists on another commit: bump version/VERSION"; exit 1; \
		}; \
		echo "tag $$tag already points at HEAD"; \
	else \
		echo git tag -a "$$tag" -m "gogl $(TOOL_VERSION)"; \
		git tag -a "$$tag" -m "gogl $(TOOL_VERSION)"; \
	fi
	git push origin $(RELEASE_BRANCH) v$(TOOL_VERSION)
	@token="$${GITHUB_TOKEN:-$$(gh auth token)}"; \
	test -n "$$token" || { echo 'no GitHub token: run gh auth login, or set GITHUB_TOKEN'; exit 1; }; \
	echo goreleaser release --clean; \
	GITHUB_TOKEN="$$token" HOMEBREW_TAP_TOKEN="$${HOMEBREW_TAP_TOKEN:-$$token}" goreleaser release --clean

# === Examples ===

examples:
	@mkdir -p bin
	@for ex in $(EXAMPLES); do \
		echo "Building $$ex..."; \
		go build -o bin/$$ex ./examples/$$ex; \
	done
	@echo "All examples built in bin/"

examples-clean:
	rm -rf bin/

examples-test:
	@echo "Testing examples compile..."
	@for ex in $(EXAMPLES); do \
		echo "  Checking $$ex..."; \
		go build -o /dev/null ./examples/$$ex || exit 1; \
	done
	@echo "All examples compile successfully."

# === Utilities ===

utilities:
	@mkdir -p bin
	@if [ -z "$(UTILITIES)" ]; then \
		echo "No utilities to build: the command tree is being rebuilt as a single"; \
		echo "'gogl' binary. See docs/DESIGN-V2.md. The library and the four packages"; \
		echo "under utilities/internal/ are built and tested by 'make test'."; \
	else \
		for util in $(UTILITIES); do \
			echo "Building $$util..."; \
			go build -o bin/$$util ./utilities/$$util; \
		done; \
		echo "All utilities built in bin/"; \
	fi

utilities-clean:
	rm -rf bin/

install: utilities
	@mkdir -p $(INSTALL_DIR)
	@for util in $(UTILITIES); do \
		echo "Installing $$util to $(INSTALL_DIR)/$$util"; \
		install -m 755 bin/$$util $(INSTALL_DIR)/$$util; \
	done
	@echo "All utilities installed to $(INSTALL_DIR)."
	@case ":$$PATH:" in *":$(INSTALL_DIR):"*) ;; *) echo "Note: $(INSTALL_DIR) is not on your PATH.";; esac

# Regenerate docs/api/ from GL.iNet's API description. The description is fetched
# to /tmp rather than vendored: it comes from a GPL-3.0 package and this project is
# MIT.
# Remove installed binaries from both the current and the legacy location. The legacy
# sweep matters: a stale ~/bin/goglps shadowed a fresh build twice, and each time the
# symptom was a flag that "did not exist".
uninstall:
	@for util in $(UTILITIES) gogl; do \
		for dir in $(INSTALL_DIR) $(LEGACY_INSTALL_DIR); do \
			if [ -e "$$dir/$$util" ]; then \
				echo "Removing $$dir/$$util"; \
				rm -f "$$dir/$$util"; \
			fi; \
		done; \
	done
	@echo "Uninstalled."

# Check the documentation against the binaries rather than against memory.
#
# Two classes of drift this catches, both of which happened: a flag documented that does
# not exist (or exists and is undocumented), and a Go snippet in README.md that no longer
# compiles after a signature change.
check-docs: utilities
	@scripts/check-docs.sh

# Hardware-in-the-loop test. Writes to a real router and restores what it found.
#
# Not part of `make test`, and never will be: `make test` runs against an in-process mock
# with no hardware, and mixing the two would make a green suite mean two different things.
hil-test: install
	@scripts/hil-test.sh $(HIL_ARGS)

api-docs:
	./scripts/fetch-api-description.sh /tmp/gl-api-description.json
	python3 scripts/generate-api-docs.py /tmp/gl-api-description.json

help:
	@echo "Usage: make [target]"
	@echo ""
	@echo "Main targets:"
	@echo "  all           Run lint, test, and build"
	@echo "  build         Build the module and utilities into bin/"
	@echo "  test          Run all tests"
	@echo "  run-tests     Alias for test"
	@echo "  lint          Run linter"
	@echo "  clean         Clean all build artifacts"
	@echo "  coverage      Generate coverage report"
	@echo ""
	@echo "Release targets:"
	@echo "  prereqs       Install goreleaser if missing"
	@echo "  snapshot      Build every release artifact into dist/, publish nothing"
	@echo "  deb           Build the .deb packages into dist/ (via snapshot)"
	@echo "  release       Tag HEAD vX.Y.Z from version/VERSION, push main + tag, publish"
	@echo ""
	@echo "Example targets:"
	@echo "  examples        Build all examples to bin/"
	@echo "  examples-clean  Remove example binaries"
	@echo "  examples-test   Verify all examples compile"
	@echo ""
	@echo "Utility targets:"
	@echo "  utilities       Build all utilities to bin/"
	@echo "  utilities-clean Remove utility binaries"
	@echo "  install         Build and install to ~/.local/bin (override INSTALL_DIR)"
	@echo "  uninstall       Remove installed binaries, including from the legacy ~/bin"
	@echo ""
	@echo "Documentation targets:"
	@echo "  check-docs      Verify README flags and links against the built binaries"
	@echo "  hil-test        Run the hardware-in-the-loop test (writes to a real router)"
	@echo "  api-docs        Regenerate docs/api/ from GL.iNet's API description"
