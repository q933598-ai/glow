# Glow

**A Linux VPN client for AngelOS — Rust backend, native Quickshell integration.**

> Early development. The first VLESS connection path is implemented. It has not yet been tested against a user's real VPN server or on a real CachyOS desktop.

Glow is designed as a standalone Linux service with a native AngelOS panel plugin. The VPN process is independent of Niri and Quickshell.

## Current MVP

- [x] Parse individual VLESS share links.
- [x] Generate sing-box configuration for TUN and System Proxy.
- [x] Map TLS, Reality, WebSocket, gRPC, HTTP, HTTPUpgrade and QUIC link parameters.
- [x] Store profiles with owner-only permissions.
- [x] Validate generated config using `sing-box check`.
- [x] Run sing-box from the Rust CLI.
- [x] Support GUI profile import over stdin without exposing the VLESS link in argv.
- [x] Preflight the VLESS outbound through a temporary loopback proxy before applying TUN routes or desktop proxy settings.
- [x] Provide a systemd unit template for TUN autostart.
- [x] AngelOS panel popup with profile import, mode selection, status and start/stop controls.
- [ ] Persistent daemon IPC for independent lifecycle and live event streaming.
- [ ] Subscription URL refresh and multi-profile UI.
- [ ] Test against real provider profiles on Arch/CachyOS.

## Requirements

- Linux.
- Rust 1.85+ and Cargo to build Glow.
- sing-box 1.14.11+ as an external executable. On Arch/CachyOS: `sudo pacman -S sing-box`.
- TUN mode: root or `CAP_NET_ADMIN`, plus `/dev/net/tun`.
- System Proxy mode: a supported logged-in desktop session. Some applications ignore system proxy settings and may bypass it.

sing-box is an external networking engine, not embedded into Glow. References:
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

Install the engine:

```bash
sudo pacman -S sing-box
```

Install and register the AngelOS plugin from the repository root:

```bash
bash scripts/install-angelos-plugin.sh
```

The installer copies the plugin to `~/.config/angelos/plugins/glow`, validates its manifest and reloads AngelOS so the updated QML files are picked up. Then open AngelOS → Settings → Plugins and enable Glow.

To avoid a password prompt every time you start or stop TUN, install the narrowly-scoped Polkit rule once:

```bash
bash scripts/install-polkit-rule.sh
```

It grants active local members of `wheel` permission to start and stop only `glow.service`. It does not grant general root access or permission to edit system units. Importing/replacing the system TUN profile still requires administrator authorization.

System Proxy runs inside the logged-in desktop session and should **not** be started with sudo.

Import a profile from the terminal (the link prompt is hidden):

```bash
glow import --name default
```

For the AngelOS panel popup, install the user unit once from the repository root:

```bash
mkdir -p ~/.config/systemd/user
install -Dm644 systemd/glow-user@.service ~/.config/systemd/user/glow-user@.service
systemctl --user daemon-reload
```

After that, the shield popup can import a profile, select it, and start/stop its System Proxy session. In the import dialog, select **System Proxy** first to save a user profile under `~/.config/glow/profiles/` (or `$XDG_CONFIG_HOME/glow/profiles/`) with mode `0600`.

For TUN, select **TUN** in the popup before opening the import dialog. The **Save for TUN** action requests Polkit authorization and writes the link as the system profile `/etc/glow/profiles/default.vless`, which is the file read by `glow.service`. After the import succeeds, press **Connect** in the popup. The CLI foreground command remains available:

```bash
glow connect --profile default --mode system-proxy
```

Press `Ctrl+C` to stop a foreground connection. The panel-managed connection is owned by `systemd --user`, so it survives a Quickshell reload.
## Quick start — TUN

TUN mode needs root or `CAP_NET_ADMIN`. For a one-time foreground test, import a system profile and connect it:

```bash
sudo glow import --system --name test
sudo glow connect --system --profile test --mode tun
```

Press `Ctrl+C` to stop the foreground connection. For the AngelOS popup's TUN option, use the system profile name `default` and install the system unit; the popup starts/stops it through Polkit.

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

## Secure profile input

When the link is omitted from `glow import` or `glow validate`, Glow asks for it with terminal echo disabled. This avoids putting the secret link in shell history and the process argument list. The AngelOS popup uses `glow import --stdin`; the link travels through the process input stream instead.

Passing a real link as a positional argument may expose it in shell history and process listings. Prefer the hidden prompt. Never share real links in issues, screenshots or commits.

## Preflight behavior

Before it enables TUN routing or requests desktop proxy integration, Glow:

1. Parses the VLESS link and generates a temporary sing-box config.
2. Runs `sing-box check`.
3. Starts a temporary loopback-only SOCKS5 listener with system-proxy changes disabled.
4. Attempts outbound TCP connections through the VLESS server to a small set of public HTTPS hosts.
5. Stops the temporary engine. Only after a successful probe does it start the requested TUN or System Proxy mode.

If the preflight fails, Glow returns an error and does not enable TUN routes or desktop proxy settings. This is an initial reachability check, not a guarantee that a connection will remain healthy after startup. There is no Kill Switch in this MVP.

For advanced debugging only, `--skip-preflight` can bypass this check. Do not use it for normal boot autostart.

## Routing and performance

The default route sends public Internet traffic through the selected VLESS outbound. DNS uses the remote resolver through the proxy outbound, so DNS queries are tunneled as well. Private/local IP ranges are kept direct for access to the local network.

DNS resolution uses `ipv4_only` globally. This avoids returning IPv6 records to clients when the local connection has no working IPv6 route. IPv6-only destinations will therefore not resolve through the default DNS strategy. Pinterest and OpenAI have explicit remote-DNS rules, but neither service is bypassed: their web traffic remains inside the VPN. Websites see the VPN exit IP rather than the device's ordinary public IP.

The selected VLESS server and transport determine most of the available throughput. sing-box documents standard gRPC as compatible but relatively low-performance. If a `type=grpc` profile is slow, ask the provider for an alternative VLESS transport/profile (for example TCP with Reality, if offered) and compare it with the same server. Glow cannot turn a provider's gRPC endpoint into a different server-side transport.

Linux TUN already uses sing-box `auto_redirect`, which the sing-box documentation recommends for Linux routing performance. A slow connection is not automatically a local TUN performance problem; verify the same profile in another sing-box-based client and compare a speed test with TUN off.

## Modes

| Mode | Behavior |
| --- | --- |
| `tun` | sing-box TUN inbound with `auto_route`, `strict_route` and Linux `auto_redirect`. |
| `system-proxy` | sing-box mixed HTTP/SOCKS inbound on loopback with `set_system_proxy: true`. |

TUN is the mode used by the system boot service. System Proxy is session-scoped and should be started by the logged-in user so desktop proxy settings can be applied to that session.

## Per-application routing (Linux TUN)

Glow can generate three application-routing policies using sing-box process-name rules:

| Mode | Behavior |
| --- | --- |
| `global` | All public traffic goes through VLESS (the default). |
| `bypass-selected` | All public traffic goes through VLESS except the selected processes. |
| `only-selected` | Only the selected processes go through VLESS; other public traffic is direct. |

The selected process names are applied to both traffic routing and DNS routing. Private/LAN IP destinations remain direct in every mode. Process matching is supported by sing-box on Linux; names must match the actual process names, not necessarily the display names shown in the application launcher.

List process names with:

```bash
ps -eo comm= | sort -u
```

Examples for a system TUN profile:

```bash
# Everything through VPN except Firefox and Discord
sudo glow connect --system --profile default --mode tun \
  --routing-mode bypass-selected \
  --process-name firefox --process-name discord

# Only Firefox through VPN; other public traffic is direct
sudo glow connect --system --profile default --mode tun \
  --routing-mode only-selected \
  --process-name firefox
```

Per-application routing currently applies to foreground TUN connections. System Proxy does not support this policy, and the AngelOS systemd popup still uses the default global policy; persistent settings and the application picker are planned for the next GUI/daemon milestone.

## Commands

```text
glow doctor
glow validate [vless-link] [--mode tun|system-proxy] [--routing-mode global|bypass-selected|only-selected] [--process-name NAME]
glow import [vless-link] [--name default] [--system] [--stdin] [--force]
glow profiles [--system]
glow connect [--profile default] [--mode tun|system-proxy] [--system] [--routing-mode global|bypass-selected|only-selected] [--process-name NAME]
glow status
glow stop
```

`glow status` and `glow stop` currently manage the systemd boot service. User proxy sessions are managed with `systemctl --user start|stop glow-user@<profile>.service`. The panel status reflects whether the systemd service is active; continuous server reachability monitoring is not implemented yet.

## Architecture

```text
AngelOS / Quickshell (QML plugin)
  shield · popup · settings · profile import
       │                      │
       │ System Proxy         │ TUN (Polkit)
       ▼                      ▼
  systemd --user        systemd system service
  glow-user@.service       glow.service
       │                      │
       └──────────┬───────────┘
                  ▼
             glow CLI (Rust)
  profiles · preflight · engine lifecycle
                  │
                  ▼
           sing-box (external engine)
  VLESS · TLS/Reality · transports · TUN / mixed proxy
                  │
                  ▼
             Linux networking
```

Glow owns share-link parsing, profile storage, configuration generation, preflight, process management and CLI in Rust. QML is the native AngelOS UI. The first panel version controls the existing CLI through systemd units; a persistent authenticated daemon/IPC transport is still planned.

## Security notes

- Share links contain credentials. Glow stores profile files with mode `0600` inside a mode `0700` directory.
- Generated sing-box configs also contain credentials and are created with mode `0600`; temporary configs are removed when Glow exits.
- The AngelOS password-style field masks the link on screen and sends it to the CLI over stdin; the secret still exists briefly in Quickshell process memory while importing.
- Never paste real subscription links into issues, screenshots, logs or commits.
- There is no Kill Switch in this MVP. The preflight avoids enabling routes when the initial server check fails, but it does not prevent leaks if the connection drops after it has started.
- The systemd unit grants network administration capabilities for TUN routing and nftables. Review it before enabling on a production system.

## Development

```bash
cargo check --workspace
cargo test --workspace
```

GitHub Actions installs sing-box 1.14.11 and validates generated TUN, Reality/WebSocket and System Proxy configurations. It does not connect to a real VLESS server.

## License

Not selected yet. A license will be added before the first public release.
