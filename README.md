# Glow

**A Linux VPN client for AngelOS — Rust backend, native Quickshell integration.**

> Early development. The first connection path is being implemented: VLESS share link → Rust parser → sing-box configuration → real sing-box process.

Glow is designed as a standalone Linux service with a native AngelOS panel plugin. The VPN process must be independent of Niri and Quickshell.

## Current MVP

- [x] Parse individual VLESS share links.
- [x] Generate sing-box configuration for TUN and System Proxy.
- [x] Support VLESS TCP, TLS, Reality, WebSocket, gRPC, HTTP, HTTPUpgrade and QUIC link parameters.
- [x] Save profiles with private file permissions.
- [x] Validate generated config using \`sing-box check\`.
- [x] Run sing-box in the foreground from the Rust CLI.
- [x] Provide a systemd unit template for TUN autostart.
- [ ] Persistent daemon IPC and live panel state.
- [ ] Subscription URL refresh and multi-profile UI.
- [ ] Automated end-to-end testing against real test servers.

## Requirements

- Linux.
- sing-box 1.14.11+ (Arch/CachyOS: `sudo pacman -S sing-box`). The Arch Extra package is currently available as `sing-box`.
- Rust 1.85+ and Cargo to build Glow.
- sing-box **1.14.11 stable or newer** installed as a separate executable.
- TUN mode: root or \`CAP_NET_ADMIN\`, plus \`/dev/net/tun\`.
- System Proxy mode: a supported logged-in desktop session. The mixed sing-box inbound requests system proxy setup and cleanup; applications that ignore the system proxy may still connect directly.

sing-box is an external networking engine, not embedded into Glow. Its VLESS outbound format and Linux TUN behavior are documented by the upstream project:
- [VLESS outbound](https://sing-box.sagernet.org/en/docs/configuration/outbound/vless/)
- [TLS / Reality](https://sing-box.sagernet.org/en/docs/configuration/shared/tls/)
- [TUN inbound](https://sing-box.sagernet.org/configuration/inbound/tun/)
- [Mixed inbound / System Proxy](https://sing-box.sagernet.org/en/docs/configuration/inbound/mixed/)

## Build Glow

```bash
git clone https://github.com/q933598-ai/glow.git
cd glow
cargo build --release
sudo install -Dm755 target/release/glow /usr/bin/glow
```

## Quick start — connect directly

First check that sing-box is installed:

\`\`\`bash
sing-box version
\`\`\`

Validate a VLESS link without connecting (the link is entered with terminal echo disabled):

\`\`\`bash
glow validate --mode tun
\`\`\`

Save a profile using the hidden prompt, then start TUN mode (requires root):

\`\`\`bash
sudo glow import --system --name test
sudo glow connect --system --profile test --mode tun
\`\`\`

Press \`Ctrl+C\` to stop the foreground connection.

For System Proxy, save a user profile and start it from the logged-in desktop session (do **not** use sudo):

\`\`\`bash
glow import --name default
glow connect --profile default --mode system-proxy
\`\`\`

Glow asks for the VLESS link with terminal echo disabled when it is omitted from `import` or `validate`. This avoids putting the secret link in shell history and the process argument list. Never publish your real link.

## Save a profile

Save a profile for the current user:

\`\`\`bash
glow import --name default 'vless://UUID@server.example:443?security=tls&sni=server.example#My%20Server'
glow profiles
glow connect --profile default --mode tun
\`\`\`

For system-wide boot autostart, save a profile under \`/etc/glow/profiles\`:

\`\`\`bash
sudo glow import --system --name default 'vless://UUID@server.example:443?security=reality&sni=server.example&fp=chrome&pbk=PUBLIC_KEY&sid=SHORT_ID&type=tcp&flow=xtls-rprx-vision#My%20Server'
sudo install -Dm644 systemd/glow.service /etc/systemd/system/glow.service
sudo systemctl daemon-reload
sudo systemctl enable --now glow.service
sudo systemctl status glow.service
\`\`\`

This system unit starts TUN mode before graphical login. Stop it from TTY with:

\`\`\`bash
sudo systemctl stop glow.service
\`\`\`

Logs:

\`\`\`bash
sudo journalctl -u glow.service -f
\`\`\`

The system service uses a profile in \`/etc/glow/profiles/default.vless\`; it does not read a user's home directory.

## Modes

| Mode | Behavior |
| --- | --- |
| \`tun\` | sing-box TUN inbound with \`auto_route\`, \`strict_route\` and Linux \`auto_redirect\`. |
| \`system-proxy\` | sing-box mixed HTTP/SOCKS inbound on loopback with \`set_system_proxy: true\`. |

TUN is the mode used by the system boot service. System Proxy is session-scoped and should be started by the logged-in user so the desktop proxy settings can be applied to that session.

## Commands

\`\`\`text
glow doctor
glow validate <vless-link> [--mode tun|system-proxy]
glow import [vless-link] [--name default] [--system] [--force]
glow profiles [--system]
glow connect [--profile default] [--mode tun|system-proxy]
glow status
glow stop
\`\`\`

\`glow status\` and \`glow stop\` currently manage the systemd boot service. A foreground connection is stopped with Ctrl+C.

## Architecture

\`\`\`text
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
\`\`\`

Glow owns share-link parsing, profile storage, configuration generation, process management, CLI and future IPC in Rust. QML is used only for the native AngelOS panel and UI.

## Security notes

- Share links contain credentials. Glow stores profile files with mode \`0600\` inside a mode \`0700\` directory.
- Generated sing-box configs also contain credentials and are created with mode \`0600\`; temporary configs are removed when Glow exits.
- Never paste real subscription links into issues, screenshots, logs or commits.
- There is no Kill Switch in this MVP. If the engine exits, sing-box should clean up its TUN and proxy state; do not treat this as a firewall leak-prevention guarantee.
- The systemd unit grants network administration capabilities for TUN routing and nftables. Review it before enabling on a production system.

## Development

\`\`\`bash
cargo check --workspace
cargo test --workspace
\`\`\`

## License

Not selected yet. A license will be added before the first public release.
