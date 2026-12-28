# Glow

**A Linux VPN client for AngelOS — Rust backend, native Quickshell integration.**

> Early development. The first connection path is implemented: VLESS share link → Rust parser → sing-box configuration → real sing-box process.

Glow is designed as a standalone Linux service with a native AngelOS panel plugin. The VPN process is independent of Niri and Quickshell.

## Current MVP

- [x] Parse individual VLESS share links.
- [x] Generate sing-box configuration for TUN and System Proxy.
- [x] Support VLESS TCP, TLS, Reality, WebSocket, gRPC, HTTP, HTTPUpgrade and QUIC link parameters.
- [x] Save profiles with private file permissions.
- [x] Validate generated config using `sing-box check`.
- [x] Run sing-box in the foreground from the Rust CLI.
- [x] Provide a systemd unit template for TUN autostart.
- [ ] Persistent daemon IPC and live panel state.
- [ ] Subscription URL refresh and multi-profile UI.
- [ ] Automated end-to-end testing against real test servers.

## Requirements

- Linux.
- sing-box 1.14.11+ (Arch/CachyOS: `sudo pacman -S sing-box`).
- Rust 1.85+ and Cargo to build Glow.
- TUN mode: root or `CAP_NET_ADMIN`, plus `/dev/net/tun`.
- System Proxy mode: a supported logged-in desktop session. The mixed sing-box inbound requests system proxy setup and cleanup; applications that ignore the system proxy may still connect directly.

sing-box is an external networking engine, not embedded into Glow. Its VLESS outbound format and Linux TUN behavior are documented by the upstream project:
- [VLESS outbound](https://sing-box.sagernet.org/en/docs/configuration/outbound/vless/)
- [TLS / Reality](https://sing-box.sagernet.org/en/docs/configuration/shared/tls/)
- [TUN inbound](https://sing-box.sagernet.org/configuration/inbound/tun/)
- [Mixed inbound / System Proxy](https://sing-box.sagernet.org/en/docs/configuration/inbound/mixed/)
- [Official installation guide](https://sing-box.sagernet.org/en/docs/installation/package-manager/)

## Build Glow

```bash
git clone https://github.com/q933598-ai/glow.git
cd glow
cargo build --release
sudo install -Dm755 target/release/glow /usr/bin/glow
```

On Arch/CachyOS, install the engine with:

```bash
sudo pacman -S sing-box
```

## Quick start — System Proxy

System Proxy runs inside the logged-in desktop session and should **not** be started with sudo.

Import a profile. Glow prompts for the VLESS link with terminal echo disabled:

```bash
glow import --name default
glow connect --profile default --mode system-proxy
```

Press `Ctrl+C` to stop the foreground connection. Glow stores the profile under `~/.config/glow/profiles/` (or `$XDG_CONFIG_HOME/glow/profiles/`) with mode `0600`.

## Quick start — TUN

TUN mode needs root or `CAP_NET_ADMIN`. For a one-time foreground test, import a system profile and connect it:

```bash
sudo glow import --system --name test
sudo glow connect --system --profile test --mode tun
```

Press `Ctrl+C` to stop the foreground connection.

## Boot autostart (before graphical login)

The system unit starts TUN mode independently of Niri and Quickshell. Import a system profile first, then install and enable the unit:

```bash
sudo glow import --system --name default
sudo install -Dm644 systemd/glow.service /etc/systemd/system/glow.service
sudo systemctl daemon-reload
sudo systemctl enable --now glow.service
sudo systemctl status glow.service
```

Stop it from TTY:

```bash
sudo systemctl stop glow.service
```

Logs:

```bash
sudo journalctl -u glow.service -f
```

The system service uses `/etc/glow/profiles/default.vless`; it does not read a user's home directory.

## Validate a link without connecting

For a link you only want to test, Glow also supports a hidden prompt:

```bash
glow validate --mode tun
```

This runs the Rust parser and then `sing-box check` against a generated temporary configuration. The config is created with mode `0600` and removed after validation.

If you pass a link as a positional argument to `import` or `validate`, it may be visible in shell history and the process argument list. Prefer the hidden prompt.

## Modes

| Mode | Behavior |
| --- | --- |
| `tun` | sing-box TUN inbound with `auto_route`, `strict_route` and Linux `auto_redirect`. |
| `system-proxy` | sing-box mixed HTTP/SOCKS inbound on loopback with `set_system_proxy: true`. |

TUN is the mode used by the system boot service. System Proxy is session-scoped and should be started by the logged-in user so the desktop proxy settings can be applied to that session.

## Commands

```text
glow doctor
glow validate [vless-link] [--mode tun|system-proxy]
glow import [vless-link] [--name default] [--system] [--force]
glow profiles [--system]
glow connect [--profile default] [--mode tun|system-proxy] [--system]
glow status
glow stop
```

`glow status` and `glow stop` currently manage the systemd boot service. A foreground connection is stopped with Ctrl+C.

## Architecture

```text
AngelOS / Quickshell (QML plugin)
  panel shield · popup · settings · manager window
                  │
                  │ planned local IPC
                  ▼
             glow-daemon (Rust)
  profiles · subscriptions · connection state · policy
                  │
                  ▼
           sing-box (external engine)
  VLESS · TLS/Reality · transport · TUN / mixed proxy
                  │
                  ▼
             Linux networking
```

Glow owns share-link parsing, profile storage, configuration generation, process management, CLI and future IPC in Rust. QML is used only for the native AngelOS panel and UI.

## Security notes

- Share links contain credentials. Glow stores profile files with mode `0600` inside a mode `0700` directory.
- Generated sing-box configs also contain credentials and are created with mode `0600`; temporary configs are removed when Glow exits.
- Never paste real subscription links into issues, screenshots, logs or commits.
- There is no Kill Switch in this MVP. If the engine exits, sing-box should clean up its TUN and proxy state; do not treat this as a firewall leak-prevention guarantee.
- The systemd unit grants network administration capabilities for TUN routing and nftables. Review it before enabling on a production system.

## Development

```bash
cargo check --workspace
cargo test --workspace
```

GitHub Actions also installs sing-box 1.14.11 and validates generated TUN, Reality/WebSocket and System Proxy configs.

## License

Not selected yet. A license will be added before the first public release.
