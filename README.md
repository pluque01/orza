# Orza

[![CI](https://github.com/pluque01/orza/actions/workflows/ci.yml/badge.svg)](https://github.com/pluque01/orza/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/pluque01/orza)](https://github.com/pluque01/orza/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Navigate remote systems from your terminal.

Orza is a terminal-first SSH connection manager. Organize remote connections in a hierarchical
catalog, manage them with a CLI or keyboard-driven TUI, and open SSH sessions and session-only TCP
tunnels with host-key verification. Orza keeps its catalog separate from your OpenSSH configuration.

## Install

On Linux or macOS (`amd64` or `arm64`), install or update to the latest stable release with

```sh
installer=$(curl -fsSL https://raw.githubusercontent.com/pluque01/orza/main/scripts/install.sh) &&
  bash -c "$installer" orza-install
```

To install a [specific release](https://github.com/pluque01/orza/releases), pass its tag.

```sh
installer=$(curl -fsSL https://raw.githubusercontent.com/pluque01/orza/main/scripts/install.sh) &&
  bash -c "$installer" orza-install --version v0.6.1
```

The installer verifies the release archive's SHA-256 checksum and installs the executable in a
user-owned directory. Follow the installer’s `PATH` instructions if needed, then check the version.

```sh
orza --version
```

Run `orza` in a VT-capable terminal to open the TUI. The
[installation guide](docs/user-guide.md#requirements-and-downloads) covers manual downloads,
including Windows, and uninstalling.

## Documentation

The [user guide](docs/user-guide.md) covers source builds, CLI and TUI usage, authentication, host
verification, and data recovery. Orza is in pre-1.0 development.

See [contributing](CONTRIBUTING.md) and [security reporting](SECURITY.md).
