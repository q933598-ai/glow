//! Engine-neutral domain types and VLESS-to-sing-box configuration for Glow.

use std::collections::{HashMap, HashSet};

use percent_encoding::percent_decode_str;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use thiserror::Error;
use url::Url;
use uuid::Uuid;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum ConnectionMode {
    /// Route system traffic through a virtual network interface.
    #[default]
    Tun,
    /// Expose a local mixed HTTP/SOCKS proxy and request desktop proxy integration.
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

/// How selected desktop applications are routed while TUN is active.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum RoutingMode {
    /// All public traffic uses the VLESS proxy (the existing Glow behavior).
    #[default]
    Global,
    /// All public traffic uses the proxy except the selected processes.
    BypassSelected,
    /// Only the selected processes use the proxy; other public traffic is direct.
    OnlySelected,
}

/// Per-application routing policy for sing-box on Linux.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, Default)]
pub struct RoutingSettings {
    pub mode: RoutingMode,
    #[serde(default)]
    pub selected_processes: Vec<String>,
}

#[derive(Debug, Error, Clone, PartialEq, Eq)]
pub enum RoutingSettingsError {
    #[error("at most 64 application process names can be selected")]
    TooManyProcesses,
    #[error("process names must be non-empty, trimmed, at most 255 bytes, and contain no control characters")]
    InvalidProcessName,
    #[error("select at least one process for an application-specific routing mode")]
    NoProcessesSelected,
    #[error("the selected process list contains a duplicate name")]
    DuplicateProcessName,
    #[error("per-application routing is available in TUN mode, not System Proxy mode")]
    SystemProxyDoesNotSupportAppRouting,
}

impl RoutingSettings {
    pub fn validate(&self) -> Result<(), RoutingSettingsError> {
        if self.selected_processes.len() > 64 {
            return Err(RoutingSettingsError::TooManyProcesses);
        }
        if self.mode != RoutingMode::Global && self.selected_processes.is_empty() {
            return Err(RoutingSettingsError::NoProcessesSelected);
        }

        let mut unique = HashSet::new();
        for name in &self.selected_processes {
            if name.is_empty()
                || name.trim() != name
                || name.len() > 255
                || name.chars().any(char::is_control)
            {
                return Err(RoutingSettingsError::InvalidProcessName);
            }
            if !unique.insert(name.as_str()) {
                return Err(RoutingSettingsError::DuplicateProcessName);
            }
        }

        Ok(())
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

#[derive(Debug, Error)]
pub enum VlessParseError {
    #[error("expected a complete VLESS share link starting with vless://; the copied input appears incomplete or has no URL scheme")]
    MissingScheme,
    #[error("invalid share link: {0}")]
    Url(#[from] url::ParseError),
    #[error("only vless:// links are supported by this first connector")]
    UnsupportedScheme,
    #[error("VLESS link is missing a server address")]
    MissingServer,
    #[error("VLESS link is missing an explicit server port")]
    MissingPort,
    #[error("VLESS link is missing a user UUID")]
    MissingUuid,
    #[error("VLESS user UUID is invalid")]
    InvalidUuid,
    #[error("only encryption=none is supported for VLESS links")]
    UnsupportedEncryption,
    #[error("unsupported VLESS security mode: {0}")]
    UnsupportedSecurity(String),
    #[error("Reality links must include the pbk public key")]
    MissingRealityPublicKey,
    #[error("Reality short ID must be even-length hexadecimal and at most 16 characters (8 bytes)")]
    InvalidRealityShortId,
    #[error("unsupported VLESS transport: {0}")]
    UnsupportedTransport(String),
}

/// Parsed VLESS share link. Sensitive outbound fields are intentionally private
/// and must never be logged or formatted with Debug.
#[derive(Clone)]
pub struct VlessProfile {
    name: String,
    server: String,
    server_port: u16,
    outbound: Value,
}

impl VlessProfile {
    pub fn parse(link: &str) -> Result<Self, VlessParseError> {
        // Clipboard managers sometimes add surrounding whitespace or a UTF-8 BOM.
        let link = link.trim().trim_start_matches('\u{feff}').trim();
        if !link.contains("://") {
            return Err(VlessParseError::MissingScheme);
        }
        let url = Url::parse(link)?;
        if url.scheme() != "vless" {
            return Err(VlessParseError::UnsupportedScheme);
        }

        let server = url.host_str().ok_or(VlessParseError::MissingServer)?.to_owned();
        let server_port = url.port().ok_or(VlessParseError::MissingPort)?;
        let raw_uuid = url.username();
        if raw_uuid.is_empty() {
            return Err(VlessParseError::MissingUuid);
        }
        let uuid = Uuid::parse_str(raw_uuid).map_err(|_| VlessParseError::InvalidUuid)?;

        let params: HashMap<String, String> = url
            .query_pairs()
            .map(|(key, value)| (key.to_ascii_lowercase(), value.into_owned()))
            .collect();

        let encryption = param(&params, "encryption").unwrap_or("none");
        if !encryption.eq_ignore_ascii_case("none") {
            return Err(VlessParseError::UnsupportedEncryption);
        }

        let security = param(&params, "security").unwrap_or("none").to_ascii_lowercase();
        let flow = param(&params, "flow");
        let mut outbound = json!({
            "type": "vless",
            "tag": "proxy",
            "server": server,
            "server_port": server_port,
            "uuid": uuid.to_string()
        });

        if let Some(flow) = flow.filter(|value| !value.is_empty()) {
            outbound["flow"] = json!(flow);
        }

        match security.as_str() {
            "none" | "" => {}
            "tls" | "reality" => {
                let mut tls = json!({ "enabled": true });
                if let Some(server_name) = param_any(&params, &["sni", "servername"]) {
                    tls["server_name"] = json!(server_name);
                }
                if let Some(alpn) = param(&params, "alpn") {
                    let values: Vec<&str> = alpn.split(',').filter(|v| !v.is_empty()).collect();
                    if !values.is_empty() {
                        tls["alpn"] = json!(values);
                    }
                }
                if bool_param(&params, "allowinsecure") || bool_param(&params, "insecure") {
                    tls["insecure"] = json!(true);
                }
                if let Some(fingerprint) = param(&params, "fp") {
                    if !fingerprint.is_empty() {
                        tls["utls"] = json!({
                            "enabled": true,
                            "fingerprint": fingerprint
                        });
                    }
                }
                if security == "reality" {
                    let public_key = param_any(&params, &["pbk", "publickey"])
                        .filter(|value| !value.is_empty())
                        .ok_or(VlessParseError::MissingRealityPublicKey)?;
                    let short_id = param_any(&params, &["sid", "shortid"]).unwrap_or("");
                    if short_id.len() > 16 || short_id.len() % 2 != 0 || !short_id.bytes().all(|b| b.is_ascii_hexdigit()) {
                        return Err(VlessParseError::InvalidRealityShortId);
                    }
                    tls["reality"] = json!({
                        "enabled": true,
                        "public_key": public_key,
                        "short_id": short_id
                    });
                }
                outbound["tls"] = tls;
            }
            other => return Err(VlessParseError::UnsupportedSecurity(other.to_owned())),
        }

        let transport = param(&params, "type").unwrap_or("tcp").to_ascii_lowercase();
        let path = param(&params, "path").unwrap_or("/");
        let host_header = param(&params, "host");
        match transport.as_str() {
            "tcp" | "raw" | "" => {}
            "ws" => {
                let mut value = json!({ "type": "ws", "path": path });
                if let Some(host) = host_header {
                    value["headers"] = json!({ "Host": host });
                }
                outbound["transport"] = value;
            }
            "grpc" => {
                let service_name = param_any(&params, &["servicename", "service_name"])
                    .unwrap_or("");
                outbound["transport"] = json!({
                    "type": "grpc",
                    "service_name": service_name
                });
            }
            "http" => {
                let mut value = json!({ "type": "http", "path": path });
                if let Some(host) = host_header {
                    value["host"] = json!([host]);
                }
                outbound["transport"] = value;
            }
            "httpupgrade" => {
                let mut value = json!({ "type": "httpupgrade", "path": path });
                if let Some(host) = host_header {
                    value["headers"] = json!({ "Host": host });
                }
                outbound["transport"] = value;
            }
            "quic" => outbound["transport"] = json!({ "type": "quic" }),
            other => return Err(VlessParseError::UnsupportedTransport(other.to_owned())),
        }

        let name = url
            .fragment()
            .map(|fragment| percent_decode_str(fragment).decode_utf8_lossy().into_owned())
            .filter(|fragment| !fragment.trim().is_empty())
            .unwrap_or_else(|| server.clone());

        Ok(Self {
            name,
            server,
            server_port,
            outbound,
        })
    }

    pub fn name(&self) -> &str {
        &self.name
    }

    pub fn server(&self) -> &str {
        &self.server
    }

    pub fn server_port(&self) -> u16 {
        self.server_port
    }

    /// Build a complete sing-box configuration using Glow's default global routing.
    pub fn sing_box_config(&self, mode: ConnectionMode) -> Value {
        self.sing_box_config_with_routing(mode, &RoutingSettings::default())
            .expect("default routing settings are valid")
    }

    /// Build a sing-box configuration with an explicit application-routing policy.
    ///
    /// Process-name routing is supported by sing-box on Linux and requires TUN.
    /// The private/LAN rule remains ahead of application rules so local network
    /// access is preserved in every routing mode.
    pub fn sing_box_config_with_routing(
        &self,
        mode: ConnectionMode,
        routing: &RoutingSettings,
    ) -> Result<Value, RoutingSettingsError> {
        routing.validate()?;
        if mode == ConnectionMode::SystemProxy && routing.mode != RoutingMode::Global {
            return Err(RoutingSettingsError::SystemProxyDoesNotSupportAppRouting);
        }

        let inbound = match mode {
            ConnectionMode::Tun => json!({
                "type": "tun",
                "tag": "tun-in",
                "interface_name": "glow0",
                "address": ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
                "mtu": 1500,
                "stack": "mixed",
                "auto_route": true,
                "strict_route": true,
                "auto_redirect": true
            }),
            ConnectionMode::SystemProxy => json!({
                "type": "mixed",
                "tag": "mixed-in",
                "listen": "127.0.0.1",
                "listen_port": 2080,
                "set_system_proxy": true
            }),
        };

        let process_outbound = match routing.mode {
            RoutingMode::Global => None,
            RoutingMode::BypassSelected => Some("direct"),
            RoutingMode::OnlySelected => Some("proxy"),
        };
        let mut route_rules = vec![
            json!({ "action": "sniff" }),
            json!({ "protocol": "dns", "action": "hijack-dns" }),
            json!({ "ip_is_private": true, "outbound": "direct" }),
        ];

        if let Some(outbound) = process_outbound {
            if !routing.selected_processes.is_empty() {
                route_rules.push(json!({
                    "process_name": routing.selected_processes,
                    "outbound": outbound
                }));
            }
        }

        // Keep the existing service-specific routes for global and bypass modes.
        // In OnlySelected mode, unselected applications must remain direct.
        if routing.mode != RoutingMode::OnlySelected {
            route_rules.push(json!({
                "domain_suffix": [
                    "pinterest.com",
                    "pinterest.net",
                    "pinimg.com",
                    "pinterestcdn.com"
                ],
                "outbound": "proxy"
            }));
        }

        let mut dns_rules = Vec::new();
        let process_dns_server = match routing.mode {
            RoutingMode::Global => None,
            RoutingMode::BypassSelected => Some("local"),
            RoutingMode::OnlySelected => Some("remote"),
        };
        if let Some(server) = process_dns_server {
            if !routing.selected_processes.is_empty() {
                dns_rules.push(json!({
                    "process_name": routing.selected_processes,
                    "action": "route",
                    "server": server,
                    "strategy": "ipv4_only"
                }));
            }
        }

        // Preserve the established service DNS routing outside OnlySelected mode.
        if routing.mode != RoutingMode::OnlySelected {
            dns_rules.push(json!({
                "domain_suffix": [
                    "pinterest.com",
                    "pinterest.net",
                    "pinimg.com",
                    "pinterestcdn.com"
                ],
                "action": "route",
                "server": "remote",
                "strategy": "ipv4_only"
            }));
            dns_rules.push(json!({
                "domain_suffix": [
                    "chatgpt.com",
                    "openai.com",
                    "oaistatic.com",
                    "oaiusercontent.com",
                    "openaimerge.com"
                ],
                "domain": ["challenges.cloudflare.com"],
                "action": "route",
                "server": "remote",
                "strategy": "ipv4_only"
            }));
        }

        let dns_final = match routing.mode {
            RoutingMode::OnlySelected => "local",
            RoutingMode::Global | RoutingMode::BypassSelected => "remote",
        };
        let final_outbound = match routing.mode {
            RoutingMode::OnlySelected => "direct",
            RoutingMode::Global | RoutingMode::BypassSelected => "proxy",
        };

        Ok(json!({
            "log": {
                "level": "info",
                "timestamp": true
            },
            "dns": {
                "servers": [
                    {
                        "type": "udp",
                        "tag": "local",
                        "server": "1.1.1.1"
                    },
                    {
                        "type": "tls",
                        "tag": "remote",
                        "server": "1.1.1.1",
                        "server_port": 853,
                        "detour": "proxy"
                    }
                ],
                "rules": dns_rules,
                "final": dns_final,
                "strategy": "ipv4_only"
            },
            "inbounds": [inbound],
            "outbounds": [
                self.outbound.clone(),
                { "type": "direct", "tag": "direct" }
            ],
            "route": {
                "rules": route_rules,
                "default_domain_resolver": "local",
                "auto_detect_interface": true,
                "final": final_outbound
            }
        }))
    }
}

fn param<'a>(params: &'a HashMap<String, String>, key: &str) -> Option<&'a str> {
    params.get(key).map(String::as_str)
}

fn param_any<'a>(params: &'a HashMap<String, String>, keys: &[&str]) -> Option<&'a str> {
    keys.iter().find_map(|key| param(params, key))
}

fn bool_param(params: &HashMap<String, String>, key: &str) -> bool {
    matches!(
        param(params, key).map(str::to_ascii_lowercase).as_deref(),
        Some("1" | "true" | "yes")
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    const UUID: &str = "bf000d23-0752-40b4-affe-68f7707a9661";

    #[test]
    fn parses_vless_tcp_without_tls() {
        let link = format!("vless://{UUID}@example.org:443#Home");
        let profile = VlessProfile::parse(&link).expect("valid VLESS link");
        assert_eq!(profile.name(), "Home");
        assert_eq!(profile.server(), "example.org");
        assert_eq!(profile.server_port(), 443);
        assert!(profile.outbound.get("tls").is_none());
    }

    #[test]
    fn parses_reality_and_websocket_transport() {
        let link = format!(
            "vless://{UUID}@edge.example.org:443?encryption=none&security=reality&sni=cdn.example.org&fp=chrome&pbk=PUBLICKEY&sid=abcd&type=ws&host=cdn.example.org&path=%2Fgate#Test%20Node"
        );
        let profile = VlessProfile::parse(&link).expect("valid Reality link");
        assert_eq!(profile.name(), "Test Node");
        assert_eq!(profile.outbound["tls"]["reality"]["public_key"], "PUBLICKEY");
        assert_eq!(profile.outbound["tls"]["server_name"], "cdn.example.org");
        assert_eq!(profile.outbound["transport"]["type"], "ws");
        assert_eq!(profile.outbound["transport"]["path"], "/gate");
        assert_eq!(profile.outbound["transport"]["headers"]["Host"], "cdn.example.org");
    }

    #[test]
    fn accepts_reality_short_id_up_to_eight_bytes_and_grpc_service_name() {
        let link = format!(
            "vless://{UUID}@edge.example.org:443?encryption=none&security=reality&sni=cdn.example.org&fp=firefox&pbk=PUBLICKEY&sid=0123456789abcdef&type=grpc&serviceName=livestreamcontent"
        );
        let profile = VlessProfile::parse(&link).expect("16-character Reality short ID is valid");
        assert_eq!(profile.outbound["tls"]["reality"]["short_id"], "0123456789abcdef");
        assert_eq!(profile.outbound["transport"]["type"], "grpc");
        assert_eq!(profile.outbound["transport"]["service_name"], "livestreamcontent");
    }

    #[test]
    fn rejects_reality_short_id_longer_than_eight_bytes() {
        let link = format!(
            "vless://{UUID}@edge.example.org:443?security=reality&pbk=PUBLICKEY&sid=0123456789abcdef01"
        );
        assert!(matches!(
            VlessProfile::parse(&link),
            Err(VlessParseError::InvalidRealityShortId)
        ));
    }

    #[test]
    fn rejects_odd_length_reality_short_id() {
        let link = format!(
            "vless://{UUID}@edge.example.org:443?security=reality&pbk=PUBLICKEY&sid=abcde"
        );
        assert!(matches!(
            VlessProfile::parse(&link),
            Err(VlessParseError::InvalidRealityShortId)
        ));
    }

    #[test]
    fn routes_all_pinterest_and_chatgpt_through_vpn_with_ipv4_dns() {
        let link = format!("vless://{UUID}@example.org:443");
        let profile = VlessProfile::parse(&link).expect("valid VLESS link");
        let config = profile.sing_box_config(ConnectionMode::Tun);

        let pinterest_route = &config["route"]["rules"][3];
        assert_eq!(pinterest_route["outbound"], "proxy");
        let pinterest_domains = pinterest_route["domain_suffix"]
            .as_array()
            .expect("Pinterest route suffixes");
        for domain in ["pinterest.com", "pinterest.net", "pinimg.com", "pinterestcdn.com"] {
            assert!(pinterest_domains.iter().any(|entry| entry == domain));
        }

        let pinterest_dns = &config["dns"]["rules"][0];
        assert_eq!(pinterest_dns["action"], "route");
        assert_eq!(pinterest_dns["server"], "remote");
        assert_eq!(pinterest_dns["strategy"], "ipv4_only");
        for domain in ["pinterest.com", "pinterest.net", "pinimg.com", "pinterestcdn.com"] {
            assert!(pinterest_dns["domain_suffix"]
                .as_array()
                .expect("Pinterest DNS suffixes")
                .iter()
                .any(|entry| entry == domain));
        }

        let openai_dns = &config["dns"]["rules"][1];
        assert_eq!(openai_dns["action"], "route");
        assert_eq!(openai_dns["server"], "remote");
        assert_eq!(openai_dns["strategy"], "ipv4_only");
        assert!(openai_dns["domain_suffix"]
            .as_array()
            .expect("OpenAI DNS suffixes")
            .iter()
            .any(|domain| domain == "chatgpt.com"));
        assert_eq!(config["route"]["final"], "proxy");
        assert_eq!(config["dns"]["final"], "remote");
        assert_eq!(config["dns"]["strategy"], "ipv4_only");
    }

    #[test]
    fn routes_selected_processes_direct_while_global_traffic_uses_proxy() {
        let link = format!("vless://{UUID}@example.org:443");
        let profile = VlessProfile::parse(&link).expect("valid VLESS link");
        let routing = RoutingSettings {
            mode: RoutingMode::BypassSelected,
            selected_processes: vec!["firefox".to_owned(), "discord".to_owned()],
        };
        let config = profile
            .sing_box_config_with_routing(ConnectionMode::Tun, &routing)
            .expect("valid application routing settings");

        assert_eq!(config["route"]["final"], "proxy");
        let process_rule = config["route"]["rules"]
            .as_array()
            .expect("route rules")
            .iter()
            .find(|rule| rule.get("process_name").is_some())
            .expect("process routing rule");
        assert_eq!(process_rule["outbound"], "direct");
        assert_eq!(process_rule["process_name"], json!(["firefox", "discord"]));
    }

    #[test]
    fn routes_only_selected_processes_through_proxy() {
        let link = format!("vless://{UUID}@example.org:443");
        let profile = VlessProfile::parse(&link).expect("valid VLESS link");
        let routing = RoutingSettings {
            mode: RoutingMode::OnlySelected,
            selected_processes: vec!["firefox".to_owned()],
        };
        let config = profile
            .sing_box_config_with_routing(ConnectionMode::Tun, &routing)
            .expect("valid application routing settings");

        assert_eq!(config["route"]["final"], "direct");
        let process_rule = config["route"]["rules"]
            .as_array()
            .expect("route rules")
            .iter()
            .find(|rule| rule.get("process_name").is_some())
            .expect("process routing rule");
        assert_eq!(process_rule["outbound"], "proxy");
        assert_eq!(config["route"]["rules"][2]["ip_is_private"], true);
    }

    #[test]
    fn sends_bypassed_application_dns_direct() {
        let link = format!("vless://{UUID}@example.org:443");
        let profile = VlessProfile::parse(&link).expect("valid VLESS link");
        let routing = RoutingSettings {
            mode: RoutingMode::BypassSelected,
            selected_processes: vec!["firefox".to_owned()],
        };
        let config = profile
            .sing_box_config_with_routing(ConnectionMode::Tun, &routing)
            .expect("valid application routing settings");

        assert_eq!(config["dns"]["final"], "remote");
        assert_eq!(config["dns"]["rules"][0]["process_name"], json!(["firefox"]));
        assert_eq!(config["dns"]["rules"][0]["server"], "local");
    }

    #[test]
    fn sends_only_selected_application_dns_through_vpn() {
        let link = format!("vless://{UUID}@example.org:443");
        let profile = VlessProfile::parse(&link).expect("valid VLESS link");
        let routing = RoutingSettings {
            mode: RoutingMode::OnlySelected,
            selected_processes: vec!["firefox".to_owned()],
        };
        let config = profile
            .sing_box_config_with_routing(ConnectionMode::Tun, &routing)
            .expect("valid application routing settings");

        assert_eq!(config["dns"]["final"], "local");
        assert_eq!(config["dns"]["rules"][0]["process_name"], json!(["firefox"]));
        assert_eq!(config["dns"]["rules"][0]["server"], "remote");
        assert_eq!(config["dns"]["rules"].as_array().unwrap().len(), 1);
    }

    #[test]
    fn rejects_invalid_application_routing_settings() {
        let link = format!("vless://{UUID}@example.org:443");
        let profile = VlessProfile::parse(&link).expect("valid VLESS link");
        let invalid = RoutingSettings {
            mode: RoutingMode::BypassSelected,
            selected_processes: vec!["".to_owned()],
        };
        assert!(matches!(
            profile.sing_box_config_with_routing(ConnectionMode::Tun, &invalid),
            Err(RoutingSettingsError::InvalidProcessName)
        ));
    }

    #[test]
    fn rejects_application_routing_in_system_proxy_mode() {
        let link = format!("vless://{UUID}@example.org:443");
        let profile = VlessProfile::parse(&link).expect("valid VLESS link");
        let routing = RoutingSettings {
            mode: RoutingMode::BypassSelected,
            selected_processes: vec!["firefox".to_owned()],
        };
        assert!(matches!(
            profile.sing_box_config_with_routing(ConnectionMode::SystemProxy, &routing),
            Err(RoutingSettingsError::SystemProxyDoesNotSupportAppRouting)
        ));
    }

    #[test]
    fn generates_tun_and_system_proxy_inbounds() {
        let link = format!("vless://{UUID}@example.org:443?security=tls&sni=example.org");
        let profile = VlessProfile::parse(&link).expect("valid VLESS link");
        let tun = profile.sing_box_config(ConnectionMode::Tun);
        let proxy = profile.sing_box_config(ConnectionMode::SystemProxy);
        assert_eq!(tun["inbounds"][0]["type"], "tun");
        assert_eq!(tun["inbounds"][0]["auto_redirect"], true);
        assert_eq!(proxy["inbounds"][0]["type"], "mixed");
        assert_eq!(proxy["inbounds"][0]["set_system_proxy"], true);
    }


    #[test]
    fn trims_clipboard_whitespace_and_reports_missing_scheme() {
        let link = format!("  \n vless://{UUID}@example.org:443#Home \r\n");
        let profile = VlessProfile::parse(&link).expect("whitespace around a pasted link is harmless");
        assert_eq!(profile.server(), "example.org");

        let incomplete = format!("{UUID}@example.org:443");
        assert!(matches!(
            VlessProfile::parse(&incomplete),
            Err(VlessParseError::MissingScheme)
        ));
        assert!(matches!(
            VlessProfile::parse(""),
            Err(VlessParseError::MissingScheme)
        ));
    }

    #[test]
    fn rejects_invalid_uuid_and_non_vless_scheme() {
        assert!(matches!(
            VlessProfile::parse("vless://not-a-uuid@example.org:443"),
            Err(VlessParseError::InvalidUuid)
        ));
        assert!(matches!(
            VlessProfile::parse("vmess://abc"),
            Err(VlessParseError::UnsupportedScheme)
        ));
    }
}
