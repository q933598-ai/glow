# Roadmap

## Phase 0 — Project foundation

- [x] Rust workspace and crate boundaries
- [x] Initial engine-neutral domain types
- [x] Initial versioned IPC message types
- [x] AngelOS plugin manifest and UI skeleton
- [ ] Choose project license
- [ ] Verify and select VPN engine

## Phase 1 — Daemon and TTY

- [ ] Implement local IPC transport and permissions
- [ ] Implement daemon status and lifecycle
- [ ] Implement glow status, glow on, glow off
- [ ] Add robust logs and glow doctor
- [ ] Add a recoverable systemd service

## Phase 2 — Profiles and subscriptions

- [ ] Parse individual share links
- [ ] Parse subscription URLs
- [ ] Securely store secrets
- [ ] Refresh subscriptions safely
- [ ] Add profile selection and latency checks

## Phase 3 — Networking

- [ ] Verify engine compatibility and license
- [ ] Implement TUN mode
- [ ] Implement System Proxy mode
- [ ] Handle DNS, IPv4/IPv6 and route rollback
- [ ] Test Fail Open and TTY recovery
- [ ] Consider opt-in Kill Switch only after recovery tests

## Phase 4 — AngelOS

- [ ] Implement live daemon status in the panel
- [ ] Add shield state indicator and compact popup
- [ ] Add mode/profile selection
- [ ] Add plugin settings page
- [ ] Add full manager window
- [ ] Verify Pixel and Golden Gate themes

## Phase 5 — Packaging

- [ ] Arch/CachyOS package
- [ ] Installer and clean uninstaller
- [ ] Upgrade/migration behavior
- [ ] Documentation and release checks
