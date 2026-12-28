//! System-service orchestration for Glow.
//!
//! The daemon will own the VPN engine lifecycle and all privileged networking
//! operations. It must remain independent of Niri and Quickshell.

use glow_core::{AppSettings, StatusSnapshot};

#[derive(Debug, Clone)]
pub struct DaemonState {
    pub settings: AppSettings,
    pub status: StatusSnapshot,
}

impl Default for DaemonState {
    fn default() -> Self {
        Self {
            settings: AppSettings::default(),
            status: StatusSnapshot::default(),
        }
    }
}
