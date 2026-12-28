import QtQuick

// Background entry point for future shared plugin state.
// The first GUI milestone controls the current CLI/systemd runtime directly.
// A persistent Rust daemon and authenticated IPC are still planned.
Item {
    property var plugin
}
