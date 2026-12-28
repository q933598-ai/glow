# Architecture

## Component boundaries

### glow-core

Owns stable domain concepts: connection mode, connection state, profile metadata, non-secret application settings, and engine-neutral errors. It must not depend on Quickshell or a specific VPN engine.

### glow-ipc

Defines a versioned request/response protocol for local control. The transport is planned to be a Unix-domain socket or D-Bus. Authentication/authorization and socket ownership must be decided before privileged operations are implemented.

### glow-daemon

Runs as a system service. It owns profile activation, subscription refresh, engine lifecycle, network changes, status reporting, logs and recovery. It must not require a graphical session.

### glow-cli

Provides status, connect, disconnect, mode, profiles, subscription refresh and autostart commands. It communicates with the daemon; it must not manipulate routes independently.

### angelos-plugin

A Quickshell plugin written in QML because AngelOS exposes its panel and popup plugin points through QML. It displays the daemon's state and sends user actions over the local IPC boundary. It is not responsible for VPN work.

## Connection lifecycle

1. systemd starts the daemon during boot.
2. The daemon loads non-secret settings and the selected profile.
3. It waits for the network to become usable, then attempts connection if autoconnect is enabled.
4. The selected engine reports readiness; only then does Glow publish Connected.
5. The panel plugin queries/subscribes to status when the desktop session appears.
6. If Quickshell or Niri exits, the daemon and tunnel remain independent.
7. A manual TTY disconnect updates the persistent desired state so autoconnect does not immediately undo the user's action during the same boot.

## Failure policy

The initial default is Fail Open. Connection failure must leave the ordinary network usable, report a clear error and retry according to bounded backoff. Kill Switch is a separate opt-in feature with explicit firewall state, boot recovery and TTY disable instructions.

## VPN engine decision

No engine is selected in this scaffold. A candidate must be tested for:

- VLESS, VMess, Trojan and Shadowsocks coverage required by target subscription links;
- Reality/XTLS and UDP support where applicable;
- TUN mode on Linux, route/DNS handling and IPv6 behavior;
- subscription parsing and update behavior;
- maintainership, release cadence, license and auditability;
- running as a supervised child process or a Rust library without weakening daemon isolation.

Glow's own domain model and IPC must remain engine-neutral.
