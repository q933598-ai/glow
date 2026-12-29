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
- [x] Provide system and user systemd units for TUN boot autostart and System Proxy login autostart.
- [x] Store multiple named VPN profiles independently in TUN and System Proxy modes.
- [x] Organize named profiles into editable groups and move them between groups.
- [x] Measure TCP latency through one VPN profile or all saved profiles.
- [x] Show connection uptime and configure autostart from the AngelOS panel.
- [x] AngelOS panel popup with profile import, mode selection, status and start/stop controls.
- [ ] Persistent daemon IPC for independent lifecycle and live event streaming.
- [ ] Subscription URL refresh.
- [ ] Test against real provider profiles on Arch/CachyOS.

## AngelOS popup

The shield icon opens a compact Quickshell popup anchored to the AngelOS panel. Its left rail switches between the grouped server list, connection settings and plugin information. The server page keeps the profile list beside the main connect/disconnect control.

Profiles in both TUN and System Proxy can be arranged into independent local groups. Group names can be edited by double-clicking them; a profile can be moved to another group with the arrow beside it. Group membership and the selected group are stored separately for each connection mode.

Every VPN profile has its own name and file. Importing another link never silently replaces an existing profile: duplicate names are rejected unless the CLI is explicitly called with `--force`. New profiles can be imported while a connection is active; the active VPN stays selected until you choose another server, which switches the service to that profile. Profiles can be removed from the server list; an active or autostart profile must first be switched away from, disconnected or have autostart disabled. TUN profiles live in `/etc/glow/profiles/`; System Proxy profiles live in `~/.config/glow/profiles/`.

The popup is native QML and uses the existing Glow CLI/systemd controls. It does not create a separate desktop application window. Its shield and server rack are custom AngelOS pixel bitmaps; text uses the shell's `PxText` font roles and native pixel-grid sizes. Surfaces use AngelOS `Theme.panel` / `Theme.panelAlt` tokens and a Wayland blur region, so their opacity follows the desktop's transparency and blur settings.

When a connection changes from disconnected to active, the power control shows a short four-second accent-colored aura. An original four-second phonk-style beat can play at the same time. Aura and sound have separate persistent toggles in Settings; audio playback uses `pw-play` or `paplay` when available.

The connection page shows an `HH:MM:SS` uptime based on the active systemd unit timestamp; it is restored when AngelOS reloads. Latency checks can test the selected VPN or all saved profiles. Each result runs a temporary sing-box proxy and measures a TCP connection through the VLESS route (not ICMP ping). TUN checks read root-only system profiles through a narrowly-scoped Polkit action.

The Settings page can restart the active systemd connection service and reload the AngelOS shell. The latter reloads the whole shell, not only Glow. TUN restart is limited by the installed Polkit rule to `glow.service`.

Glow currently supports **sing-box only**. Happ documents additional TUN implementations such as Xray, tun2proxy and its own built-in TUN core, but those are not drop-in executables for Glow. Each needs its own config generator, process lifecycle and routing integration; the current UI therefore does not pretend those cores are selectable yet.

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

To let the AngelOS panel manage TUN profiles without a password prompt on every click, install Glow's narrowly-scoped Polkit policy once:

```bash
bash scripts/install-polkit-rule.sh
```

It grants active local members of `wheel` passwordless access only to these fixed Glow CLI actions: `import`, `remove-profile`, `ping`, `select-system-profile` and `autostart`, plus start/stop/restart of `glow.service`. Each CLI action is a separate PolicyKit action bound to `/usr/bin/glow` and its exact subcommand; the Rust CLI still validates profile names and paths, and elevated latency checks are restricted to the trusted system `sing-box` executable. It does not grant a root shell, arbitrary `pkexec` execution, permission to edit system units, or access to unrelated services. Other administrative actions continue to require authentication.

System Proxy runs inside the logged-in desktop session and should **not** be started with sudo.

Import a profile from the terminal (the link prompt is hidden):

```bash
glow import --name default
```

Install both systemd units once from the repository root:

```bash
bash scripts/install-systemd-units.sh
```

This installs the system TUN service and the per-profile System Proxy user unit, then reloads both systemd managers. For older installations it also makes `/etc/glow/profiles` searchable so the panel can list profile names without making the VLESS files readable.

After that, the shield popup can import a profile, select it, and start/stop its System Proxy session. In the import dialog, select **System Proxy** first to save a user profile under `~/.config/glow/profiles/` (or `$XDG_CONFIG_HOME/glow/profiles/`) with mode `0600`.

For TUN, select **TUN** before importing. The profile name is saved separately under `/etc/glow/profiles/<name>.vless`; selecting it in the popup updates the active system profile before starting `glow.service`. Existing profiles are not overwritten. The CLI foreground command remains available:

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

Press `Ctrl+C` to stop a foreground connection. In the AngelOS popup, you can import multiple named TUN profiles, organize them into groups, and choose which one to start. The active profile is selected before `glow.service` starts; the Polkit rule controls start/stop/restart of that service.

## Boot autostart

The Settings page has an autostart toggle for the selected profile. TUN uses the system service and can start before graphical login. System Proxy uses a user service and starts when that user logs into the desktop session.

To configure TUN autostart from the terminal:

```bash
sudo glow import --system --name home
sudo glow autostart --profile home --enable
sudo systemctl status glow.service
```

To disable it:

```bash
sudo glow autostart --profile home --disable
```

For System Proxy, enable autostart from the Glow settings while that profile is selected. Glow enables `glow-user@<profile>.service` under the user's `default.target`.

Stop it from TTY:

```bash
sudo systemctl stop glow.service
```

Logs:

```bash
sudo journalctl -u glow.service -f
```

The system service reads the selected profile name from `/etc/glow/active-profile` and the corresponding root-only file under `/etc/glow/profiles/`.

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

## Commands

```text
glow doctor
glow validate [vless-link] [--mode tun|system-proxy]
glow import [vless-link] [--name NAME] [--system] [--stdin] [--force]
glow profiles [--system]
glow remove-profile --name NAME [--system]
glow ping [--profile NAME | --all] [--system]
glow select-system-profile --profile NAME
glow autostart --profile NAME --enable|--disable
glow connect [--profile NAME] [--mode tun|system-proxy] [--system]
glow status
glow stop
```

`glow ping` starts a temporary sing-box instance for each profile and tests a TCP connection through the VLESS route. It reports the time to establish that proxied connection; it is not an ICMP echo test.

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

- Share links contain credentials. Profile files are always mode `0600`. User profile directories are mode `0700`; the system profile directory is mode `0755` so the UI can list names while profile contents remain root-readable only.
- Generated sing-box configs also contain credentials and are created with mode `0600`; temporary configs are removed when Glow exits.
- The AngelOS import form shows the VLESS link as plain text and sends it to the CLI over stdin; the secret still exists briefly in Quickshell process memory while importing. Profile files remain mode `0600`.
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
