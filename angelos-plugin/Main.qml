import QtQuick

// Background entry point. The Rust daemon owns the VPN lifecycle;
// this component will own only the session-side IPC connection/status cache.
Item {
    property var plugin
}
