# Roadmap

## Phase 0 — Project foundation

- [x] Rust workspace and crate boundaries
- [x] Engine-neutral domain types
- [x] Versioned IPC message types
- [x] AngelOS plugin manifest and UI skeleton
- [x] Select sing-box as the first external engine

## Phase 1 — First VLESS connection

- [x] Parse individual VLESS share links
- [x] Generate sing-box configs for Linux TUN and mixed System Proxy
- [x] Support TLS, Reality, WS, gRPC, HTTP, HTTPUpgrade and QUIC link parameters
- [x] Store profiles with owner-only permissions
- [x] Accept GUI profile input through stdin without putting the share link in argv
- [x] Validate config with sing-box check
- [x] Run sing-box from the Rust CLI
- [x] Check outbound reachability before enabling TUN routes or desktop proxy settings
- [x] Add TUN systemd boot service template
- [ ] Verify on a real CachyOS/Arch machine with a real VLESS test profile
- [ ] Add an Xray backend with its own VLESS config generator and lifecycle tests
- [ ] Design a real TUN-core abstraction before exposing sing-box, Xray or tun2proxy selection in the UI
- [ ] Evaluate a native Glow TUN backend; Happ's built-in TUN core is not an external dependency
- [ ] Add VMess, Trojan and Shadowsocks links

## Phase 2 — Daemon and IPC

- [ ] Run a persistent system daemon with a Unix socket
- [ ] Add socket permissions and user authorization
- [ ] Implement live status, connect, disconnect and mode requests
- [ ] Add a bounded reconnect policy and network-online handling
- [ ] Add continuous health checks so process-alive is not confused with a working tunnel

## Phase 3 — Profiles and subscriptions

- [ ] Parse subscription URLs
- [ ] Refresh subscriptions safely
- [x] Add profile selection and TCP latency checks
- [x] Keep separately named TUN and System Proxy profiles without import-time overwrite
- [x] Add editable groups and profile moves in the AngelOS UI
- [ ] Securely store subscription credentials

## Phase 4 — AngelOS

- [x] Add a theme-aware shield widget and compact popup
- [x] Add a four-second connection aura with a separately configurable sound cue
- [x] Add guarded systemd core restart and AngelOS shell reload actions
- [x] Add profile import through stdin and profile selection
- [x] Add System Proxy user-unit and TUN system-service controls
- [x] Add selected-profile connection uptime and one/all-profile TCP latency checks
- [x] Add per-profile System Proxy login autostart and selected-profile TUN boot autostart
- [ ] Replace direct CLI/systemd calls with authenticated daemon IPC
- [ ] Add the full manager window
- [ ] Verify Pixel and Golden Gate themes on a live AngelOS session

## Phase 5 — Reliability and packaging

- [ ] Test DNS, IPv4/IPv6, LAN routes and route rollback
- [ ] Test reboot, network loss and daemon crash recovery
- [ ] Test TTY recovery
- [ ] Consider opt-in Kill Switch only after recovery tests
- [ ] Arch/CachyOS package and installer
- [ ] Uninstaller and upgrade/migration behavior
- [ ] Choose project license
