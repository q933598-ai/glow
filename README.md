# Glow

**A Linux VPN client for AngelOS — Rust backend, native Quickshell integration.**

> Early development. This repository is a project scaffold, not a working VPN client yet.

Glow is planned as a standalone Linux service with a native AngelOS panel plugin. The desktop shell is optional: the VPN service must be able to start during boot and remain active without Niri or Quickshell.

## Goals

- Import a VPN URL or subscription and manage multiple profiles.
- Offer **TUN** and **System Proxy** connection modes.
- Support automatic connection before user login, independently of Niri.
- Keep the system service running when the UI or shell crashes.
- Provide a CLI for TTY recovery and administration.
- Integrate with AngelOS through its Quickshell plugin API: panel shield, compact popup, settings page and full manager window.
- Respect AngelOS themes and light/dark appearance.

## Architecture

```text
AngelOS / Quickshell (QML plugin)
  panel shield · popup · settings · manager window
                  │
                  │ local IPC
                  ▼
             glow-daemon (Rust)
  profiles · subscriptions · connection state · policy
                  │
                  ▼
           glow-core (Rust)
  engine adapter · proxy · TUN · routes · firewall
                  │
                  ▼
       selected VPN engine / Linux networking
```

The QML layer is intentionally limited to presentation and interaction. All VPN, profile, subscription, routing, persistence and system-service logic belongs in Rust.

## Planned modes

| Mode | Purpose |
| --- | --- |
| **TUN** | Route system traffic through a virtual network interface. Intended for applications that do not honor system proxy settings. |
| **System Proxy** | Run a local proxy and apply desktop/system proxy settings where supported. Some applications may ignore these settings. |

## Boot and failure policy

The system daemon is designed to start through `systemd` before graphical login. It must not depend on a user session, Niri, Quickshell or the panel plugin.

The default failure policy is **Fail Open**: if a profile cannot connect, Glow reports the error and does not claim that the VPN is active. A separate Kill Switch policy may be added later and must be explicit, observable and reversible from TTY.

## Repository layout

```text
crates/
  glow-core/       shared domain types and configuration
  glow-ipc/        versioned local IPC protocol
  glow-daemon/     system service
  glow-cli/        TTY command-line client
angelos-plugin/    Quickshell plugin for AngelOS
systemd/           system service unit template
config/            example configuration (no secrets)
docs/              architecture and roadmap
```

## Development status

The current scaffold defines the Rust workspace and initial domain/IPC types. It does **not** connect to a VPN engine, change network routes, install a system service or expose a working panel toggle yet. Engine selection is deliberately left open until protocol coverage, subscription parsing, Linux TUN support, licensing and maintenance are verified.

See [Architecture](docs/ARCHITECTURE.md) and [Roadmap](docs/ROADMAP.md).

## AngelOS integration

The plugin targets the AngelOS plugin API and uses `Skin`/shared controls so the panel follows the active AngelOS appearance. The pixel theme uses a custom shield; the Golden Gate/macOS look should use a matching monochrome system-style glyph, consistent with AngelOS theme guidance.

Install the plugin into:

```text
~/.config/angelos/plugins/glow/
```

The plugin is not installable as a functional VPN control until the daemon IPC contract is implemented.

## Build the Rust workspace

```bash
cargo check --workspace
cargo test --workspace
```

## Security principles

- Never store subscription URLs, passwords or private keys in the repository.
- Keep secrets out of logs, command-line arguments and crash reports.
- Run the privileged networking component with the minimum capabilities practical.
- Authenticate and authorize local IPC operations; do not expose an unauthenticated network control API.
- Do not enable a Kill Switch without a tested TTY recovery path.

## License

Not selected yet. A license will be added before the first public release.
