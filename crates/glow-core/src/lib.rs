//! Engine-neutral domain types for Glow.

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum ConnectionMode {
    /// Route system traffic through a virtual network interface.
    #[default]
    Tun,
    /// Use a local proxy and configure supported desktop/system proxy settings.
    SystemProxy,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum ConnectionState {
    #[default]
    Disconnected,
    WaitingForNetwork,
    Connecting,
    Connected,
    Reconnecting,
    Error,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ProfileSummary {
    pub id: String,
    pub name: String,
    pub is_subscription: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AppSettings {
    pub mode: ConnectionMode,
    pub autoconnect: bool,
    pub selected_profile: Option<String>,
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            mode: ConnectionMode::Tun,
            autoconnect: false,
            selected_profile: None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, Default)]
pub struct StatusSnapshot {
    pub state: ConnectionState,
    pub mode: ConnectionMode,
    pub profile_name: Option<String>,
    pub server_name: Option<String>,
    pub latency_ms: Option<u32>,
    pub last_error: Option<String>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_mode_is_tun_but_autoconnect_is_off_until_configured() {
        let settings = AppSettings::default();
        assert_eq!(settings.mode, ConnectionMode::Tun);
        assert!(!settings.autoconnect);
    }
}
