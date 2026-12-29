# Architecture

## Current connection path

\`\`\`text
VLESS share link
      │
      ▼
glow-core (Rust)
  URL parsing · TLS/Reality · transports · config generation
      │
      ▼
glow-daemon (Rust library)
  private config · sing-box check · temporary outbound preflight
      │
      ├── probe fails ──► no TUN routes / no desktop proxy changes
      │
      ▼
sing-box (external engine)
      │
      ├── TUN inbound (auto_route + auto_redirect)
      └── mixed HTTP/SOCKS inbound (set_system_proxy)
\`\`\`

## Engine

The initial engine is the external \`sing-box\` executable. Glow deliberately keeps the engine out of the Rust dependency graph: the project owns profile parsing, secrets, process supervision, CLI and later IPC; sing-box implements the protocol and packet engine.

The first connector supports individual VLESS links. Unsupported protocols/transports fail with an explicit error rather than silently dropping parameters.

## VLESS mapping

- URI authority: UUID, server host and explicit port.
- \`security=tls\`: sing-box TLS outbound.
- \`security=reality\`: TLS Reality outbound with \`pbk\` and \`sid\`.
- \`sni\`, \`alpn\`, \`fp\`, \`allowInsecure\`: TLS options.
- \`flow\`: VLESS flow (for example \`xtls-rprx-vision\`).
- \`type=ws/grpc/http/httpupgrade/quic\`: matching sing-box transport.
- \`host\`, \`path\`, \`serviceName\`: transport parameters.

## Preflight

Before activating the requested mode, Glow starts a temporary sing-box mixed inbound bound to loopback with \`set_system_proxy=false\`. It connects to that listener via SOCKS5 and probes outbound TCP connections to public HTTPS hosts through the configured VLESS outbound.

If no probe succeeds, the temporary engine is stopped and Glow returns an error without enabling the TUN inbound or changing desktop proxy settings. This tests initial reachability only; it is not continuous health monitoring and does not provide a Kill Switch.

## Modes

### TUN

The generated Linux TUN inbound uses an interface named \`glow0\`, IPv4/IPv6 interface addresses, \`auto_route\`, \`strict_route\` and \`auto_redirect\`. \`route.auto_detect_interface\` prevents the proxy's own outbound connection from looping back into the tunnel. Private/LAN destinations are routed directly; other traffic uses the VLESS outbound.

TUN requires \`/dev/net/tun\` and network-administration privileges. The provided systemd unit runs the TUN process in a system service before graphical login.

### System Proxy

The generated mixed inbound listens only on \`127.0.0.1:2080\` and enables sing-box \`set_system_proxy\`. This mode is intended to be launched by the logged-in user so desktop proxy settings can be changed and restored. Some applications do not honor system proxy settings and may bypass it.

## Profiles and secrets

- User profiles: `$XDG_CONFIG_HOME/glow/profiles/<name>.vless` or `~/.config/glow/profiles/<name>.vless`.
- System profiles: `/etc/glow/profiles/<name>.vless`.
- Profile names are restricted to ASCII letters, digits, hyphens and underscores.
- Profile files are mode `0600`; user profile directories are mode `0700`.
- The system profile directory is mode `0755` so the panel can list names without reading root-owned VLESS files.
- The active TUN profile name is stored in the root-owned `/etc/glow/active-profile` EnvironmentFile. The system service falls back to `default` when no selection has been made.
- Generated engine config lives in a private temporary directory or `/run/glow`, also mode `0600`.

The VLESS URL itself is never logged by Glow. Import refuses to replace an existing profile unless the CLI is explicitly given `--force`.

## Boot behavior

The systemd unit reads the selected system profile and runs:

```text
glow connect --system --profile ${GLOW_PROFILE} --mode tun
```

The AngelOS UI selects a profile by calling the root-only `glow select-system-profile --profile NAME`, which atomically updates `/etc/glow/active-profile`. TUN autostart is managed by enabling or disabling `glow.service`; the UI uses a root-authorized `glow autostart` command to update the selected profile before enabling the unit.

System Proxy uses the templated user unit `glow-user@NAME.service`, installed under the user's systemd manager and wanted by `default.target`. This starts the selected proxy profile at desktop login rather than before the graphical session.

Both are supervised foreground processes. systemd owns each process group and restarts on unexpected failures. The system TUN service remains independent of Niri, Quickshell and user login.

## Planned IPC

The existing \`glow-ipc\` crate defines versioned messages, but a Unix socket transport and authorization are not implemented yet. The AngelOS panel currently controls the runtime through existing commands and systemd:

- System Proxy: `systemctl --user start|stop glow-user@<profile>.service`, using `systemd/glow-user@.service`.
- TUN: `pkexec systemctl start|stop glow.service`; the service reads `/etc/glow/profiles/default.vless`.
- Profile import: the popup passes the VLESS link to `glow import --stdin`, avoiding command-line arguments.

The existing IPC message crate has no Unix socket transport, authorization or persistent daemon yet. The panel does not depend on a long-running Glow daemon at this stage.

The latency check command starts a temporary sing-box mixed listener on loopback with desktop proxy changes disabled, then measures a real TCP connection through the selected VLESS profile. It first tries stable HTTPS endpoints by IP (`1.1.1.1:443` and `8.8.8.8:443`) so DNS failures do not hide an otherwise working route, then falls back to `www.cloudflare.com:443` and `example.com:443`. It is a TCP connection-time probe, not ICMP ping. `glow ping --all` repeats that test for every saved profile; TUN profile checks require administrator authorization because their VLESS files are root-readable only.

## Failure behavior

The initial default is Fail Open. A failed preflight means no TUN routes or proxy settings are applied. If the connection drops after startup, there is no Kill Switch or persistent firewall block in this MVP. Engine exit cleanup and recovery must be tested before adding any firewall policy.
