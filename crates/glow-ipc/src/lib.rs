//! Versioned, transport-independent local IPC messages.

use glow_core::{ConnectionMode, ProfileSummary, StatusSnapshot};
use serde::{Deserialize, Serialize};

pub const IPC_PROTOCOL_VERSION: u16 = 1;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "command", content = "data", rename_all = "snake_case")]
pub enum Request {
    GetStatus,
    Connect { profile_id: Option<String> },
    Disconnect,
    SetMode { mode: ConnectionMode },
    ListProfiles,
    RefreshSubscriptions,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "result", content = "data", rename_all = "snake_case")]
pub enum Response {
    Status(StatusSnapshot),
    Profiles(Vec<ProfileSummary>),
    Accepted,
    Error { code: String, message: String },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Envelope<T> {
    pub protocol_version: u16,
    pub message: T,
}

impl<T> Envelope<T> {
    pub fn new(message: T) -> Self {
        Self {
            protocol_version: IPC_PROTOCOL_VERSION,
            message,
        }
    }
}
