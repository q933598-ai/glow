//! sing-box process and profile management.
//!
//! The engine is an external, separately packaged dependency. Glow parses share
//! links and builds its configuration in Rust, then launches sing-box without a
//! shell. Generated configuration contains credentials and is written mode 0600.

use std::{
    env,
    fs::{self, OpenOptions},
    io::{self, Write},
    path::{Path, PathBuf},
    process::{Command, ExitStatus},
    time::{SystemTime, UNIX_EPOCH},
};

use glow_core::{ConnectionMode, VlessParseError, VlessProfile};
use serde_json::Value;
use thiserror::Error;

#[derive(Debug, Error)]
pub enum GlowError {
    #[error(transparent)]
    Vless(#[from] VlessParseError),
    #[error("I/O error: {0}")]
    Io(#[from] io::Error),
    #[error("sing-box could not be started: {0}")]
    EngineStart(String),
    #[error("sing-box rejected the generated configuration: {0}")]
    InvalidConfig(String),
    #[error("sing-box exited with status {0}")]
    EngineFailed(String),
    #[error("profile name must contain only ASCII letters, digits, '-' or '_'")]
    InvalidProfileName,
    #[error("profile already exists (use --force to replace it)")]
    ProfileExists,
    #[error("system proxy mode must be started inside the logged-in desktop session, not by the system boot service")]
    SystemProxyFromSystemService,
}

struct TemporaryConfig {
    path: PathBuf,
    remove_directory: bool,
}

impl TemporaryConfig {
    fn create(config: &Value, system_runtime: bool) -> Result<Self, GlowError> {
        let directory = if system_runtime {
            PathBuf::from("/run/glow")
        } else {
            env::temp_dir().join(format!("glow-run-{}", std::process::id()))
        };

        fs::create_dir_all(&directory)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&directory, fs::Permissions::from_mode(0o700))?;
        }

        let path = directory.join(format!("config-{}.json", std::process::id()));
        let mut options = OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut file = options.open(&path)?;
        serde_json::to_writer_pretty(&mut file, config)
            .map_err(|error| io::Error::other(error.to_string()))?;
        file.write_all(b"\n")?;
        file.sync_all()?;

        Ok(Self {
            path,
            remove_directory: !system_runtime,
        })
    }
}

impl Drop for TemporaryConfig {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.path);
        if self.remove_directory {
            if let Some(directory) = self.path.parent() {
                let _ = fs::remove_dir(directory);
            }
        }
    }
}

fn validate_profile_name(name: &str) -> Result<(), GlowError> {
    if name.is_empty()
        || name.len() > 48
        || !name
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || byte == b'-' || byte == b'_')
    {
        return Err(GlowError::InvalidProfileName);
    }
    Ok(())
}

pub fn profile_directory(system: bool) -> Result<PathBuf, GlowError> {
    if system {
        return Ok(PathBuf::from("/etc/glow/profiles"));
    }

    if let Some(config_home) = env::var_os("XDG_CONFIG_HOME") {
        return Ok(PathBuf::from(config_home).join("glow/profiles"));
    }

    let home = env::var_os("HOME")
        .map(PathBuf::from)
        .ok_or_else(|| GlowError::EngineStart("HOME is not set".to_owned()))?;
    Ok(home.join(".config/glow/profiles"))
}

/// Save a validated VLESS link as a private profile file.
pub fn save_profile(
    name: &str,
    link: &str,
    system: bool,
    force: bool,
) -> Result<PathBuf, GlowError> {
    validate_profile_name(name)?;
    // Validate before persisting anything. The raw link remains private in the profile file.
    let _profile = VlessProfile::parse(link)?;
    let directory = profile_directory(system)?;
    fs::create_dir_all(&directory)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&directory, fs::Permissions::from_mode(0o700))?;
    }

    let destination = directory.join(format!("{name}.vless"));
    if destination.exists() && !force {
        return Err(GlowError::ProfileExists);
    }

    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let temporary = directory.join(format!(".{name}-{}-{nonce}.tmp", std::process::id()));

    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }

    let write_result = (|| -> Result<(), GlowError> {
        let mut file = options.open(&temporary)?;
        file.write_all(link.trim().as_bytes())?;
        file.write_all(b"\n")?;
        file.sync_all()?;
        fs::rename(&temporary, &destination)?;
        Ok(())
    })();

    if write_result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    write_result?;
    Ok(destination)
}

/// Return the stored VLESS share link. Do not log or display this value.
pub fn read_profile(name: &str, system: bool) -> Result<String, GlowError> {
    validate_profile_name(name)?;
    let path = profile_directory(system)?.join(format!("{name}.vless"));
    Ok(fs::read_to_string(path)?.trim().to_owned())
}

pub fn list_profiles(system: bool) -> Result<Vec<String>, GlowError> {
    let directory = profile_directory(system)?;
    if !directory.exists() {
        return Ok(Vec::new());
    }

    let mut profiles = Vec::new();
    for entry in fs::read_dir(directory)? {
        let entry = entry?;
        let path = entry.path();
        if path.extension().is_some_and(|extension| extension == "vless") {
            if let Some(stem) = path.file_stem().and_then(|value| value.to_str()) {
                if validate_profile_name(stem).is_ok() {
                    profiles.push(stem.to_owned());
                }
            }
        }
    }
    profiles.sort();
    Ok(profiles)
}

fn check_config(
    engine: &Path,
    config_file: &TemporaryConfig,
) -> Result<(), GlowError> {
    let output = Command::new(engine)
        .arg("check")
        .arg("-c")
        .arg(&config_file.path)
        .output()
        .map_err(|error| GlowError::EngineStart(format!(
            "{}: {error}. Install sing-box and ensure it is in PATH.",
            engine.display()
        )))?;

    if !output.status.success() {
        let message = String::from_utf8_lossy(&output.stderr).trim().to_owned();
        let fallback = String::from_utf8_lossy(&output.stdout).trim().to_owned();
        return Err(GlowError::InvalidConfig(if message.is_empty() {
            fallback
        } else {
            message
        }));
    }
    Ok(())
}

/// Validate a link by asking sing-box to parse the generated config.
pub fn validate_link(
    link: &str,
    mode: ConnectionMode,
    engine: &Path,
) -> Result<(), GlowError> {
    let profile = VlessProfile::parse(link)?;
    let config = profile.sing_box_config(mode);
    let config_file = TemporaryConfig::create(&config, false)?;
    check_config(engine, &config_file)
}

/// Run sing-box in the foreground. Ctrl+C and systemd stop the owning process group.
pub fn run_link(
    link: &str,
    mode: ConnectionMode,
    engine: &Path,
    system_runtime: bool,
) -> Result<ExitStatus, GlowError> {
    if system_runtime && mode == ConnectionMode::SystemProxy {
        return Err(GlowError::SystemProxyFromSystemService);
    }

    let profile = VlessProfile::parse(link)?;
    let config = profile.sing_box_config(mode);
    let config_file = TemporaryConfig::create(&config, system_runtime)?;
    check_config(engine, &config_file)?;

    let status = Command::new(engine)
        .arg("run")
        .arg("-c")
        .arg(&config_file.path)
        .status()
        .map_err(|error| GlowError::EngineStart(format!("{}: {error}", engine.display())))?;

    if !status.success() {
        return Err(GlowError::EngineFailed(status.to_string()));
    }
    Ok(status)
}

pub fn run_profile(
    name: &str,
    mode: ConnectionMode,
    engine: &Path,
    system_runtime: bool,
) -> Result<ExitStatus, GlowError> {
    let link = read_profile(name, system_runtime)?;
    run_link(&link, mode, engine, system_runtime)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_profile_path_traversal() {
        assert!(validate_profile_name("../default").is_err());
        assert!(validate_profile_name("profile/name").is_err());
        assert!(validate_profile_name("default").is_ok());
    }
}
