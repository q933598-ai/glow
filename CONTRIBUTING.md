# Contributing

Glow is in early development. Before opening a pull request:

1. Keep VPN protocol and network behavior in Rust, never in the AngelOS QML plugin.
2. Keep the engine integration behind an engine-neutral interface.
3. Do not include real subscription links, credentials, private keys or personal logs.
4. Run cargo fmt --all, cargo check --workspace and cargo test --workspace.
5. For QML changes, test both AngelOS Pixel and Golden Gate themes.
6. Any network/firewall change must include failure rollback and TTY recovery notes.
