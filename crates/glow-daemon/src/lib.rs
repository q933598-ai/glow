//! sing-box process and profile management.
//!
//! The engine is an external, separately packaged dependency. Glow parses share
//! links and builds its configuration in Rust, then launches sing-box without a
//! shell. Generated configuration contains credentials and is written mode 0600.

use std::{
    env,
    fs::{self, OpenOptions},
    io::{self, Read, Write},
    net::{IpAddr, SocketAddr, TcpListener, TcpStream},
    path::{Path, PathBuf},
    process::{Child, Command, ExitStatus, Stdio},
    sync::atomic::{AtomicBool, Ordering},
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

use glow_core::{ConnectionMode, VlessParseError, VlessProfile};
use serde_json::{json, Value};
use thiserror::Error;

static STOP_REQUESTED: AtomicBool = AtomicBool::new(false);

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
    #[error("VLESS preflight failed; no TUN routes or desktop proxy settings were applied: {0}")]
    PreflightFailed(String),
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
        // Allow the desktop user to list profile names without exposing the
        // root-only VLESS files (which remain mode 0600).
        fs::set_permissions(
            &directory,
            fs::Permissions::from_mode(if system { 0o755 } else { 0o700 }),
        )?;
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

/// Delete one saved profile without following paths outside the profile directory.
pub fn remove_profile(name: &str, system: bool) -> Result<(), GlowError> {
    validate_profile_name(name)?;
    let path = profile_directory(system)?.join(format!("{name}.vless"));
    fs::remove_file(path)?;
    Ok(())
}

/// Select the system TUN profile used by glow.service on its next start.
/// The selected name is stored separately from profile contents and is never
/// accepted from an arbitrary path or shell fragment.
pub fn set_system_profile(name: &str) -> Result<PathBuf, GlowError> {
    validate_profile_name(name)?;
    let _ = read_profile(name, true)?;
    let directory = PathBuf::from("/etc/glow");
    fs::create_dir_all(&directory)?;

    let destination = directory.join("active-profile");
    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let temporary = directory.join(format!(".active-profile-{}-{nonce}.tmp", std::process::id()));

    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }

    let write_result = (|| -> Result<(), GlowError> {
        let mut file = options.open(&temporary)?;
        writeln!(file, "GLOW_PROFILE={name}")?;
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

fn check_config(engine: &Path, config_file: &TemporaryConfig) -> Result<(), GlowError> {
    let output = Command::new(engine)
        .arg("check")
        .arg("-c")
        .arg(&config_file.path)
        .output()
        .map_err(|error| {
            GlowError::EngineStart(format!(
                "{}: {error}. Install sing-box and ensure it is in PATH.",
                engine.display()
            ))
        })?;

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

fn wait_for_proxy(child: &mut Child, port: u16) -> Result<(), GlowError> {
    let address = SocketAddr::from(([127, 0, 0, 1], port));
    for _ in 0..100 {
        if STOP_REQUESTED.load(Ordering::SeqCst) {
            return Err(GlowError::PreflightFailed("connection attempt interrupted".to_owned()));
        }
        if let Some(status) = child.try_wait()? {
            return Err(GlowError::PreflightFailed(format!(
                "sing-box exited before its local proxy became ready (status {status})"
            )));
        }
        if TcpStream::connect_timeout(&address, Duration::from_millis(150)).is_ok() {
            return Ok(());
        }
        thread::sleep(Duration::from_millis(100));
    }
    Err(GlowError::PreflightFailed(
        "sing-box did not open its temporary local proxy within 10 seconds".to_owned(),
    ))
}

fn socks5_connect(local_port: u16, target_host: &str, target_port: u16) -> Result<(), String> {
    let address = SocketAddr::from(([127, 0, 0, 1], local_port));
    let mut stream = TcpStream::connect_timeout(&address, Duration::from_secs(2))
        .map_err(|error| format!("local proxy connection failed: {error}"))?;
    stream
        .set_read_timeout(Some(Duration::from_secs(4)))
        .map_err(|error| error.to_string())?;
    stream
        .set_write_timeout(Some(Duration::from_secs(4)))
        .map_err(|error| error.to_string())?;

    stream
        .write_all(&[0x05, 0x01, 0x00])
        .map_err(|error| error.to_string())?;
    let mut greeting = [0_u8; 2];
    stream
        .read_exact(&mut greeting)
        .map_err(|error| format!("SOCKS handshake failed: {error}"))?;
    if greeting != [0x05, 0x00] {
        return Err("local proxy did not accept unauthenticated SOCKS5".to_owned());
    }

    // Use the correct SOCKS5 address type. Sending an IP literal as a domain
    // unnecessarily invokes DNS and can make a healthy route look unavailable.
    let mut request = vec![0x05, 0x01, 0x00];
    match target_host.parse::<IpAddr>() {
        Ok(IpAddr::V4(address)) => {
            request.push(0x01);
            request.extend_from_slice(&address.octets());
        }
        Ok(IpAddr::V6(address)) => {
            request.push(0x04);
            request.extend_from_slice(&address.octets());
        }
        Err(_) => {
            let host = target_host.as_bytes();
            if host.is_empty() || host.len() > u8::MAX as usize {
                return Err("invalid preflight target host".to_owned());
            }
            request.push(0x03);
            request.push(host.len() as u8);
            request.extend_from_slice(host);
        }
    }
    request.extend_from_slice(&target_port.to_be_bytes());
    stream
        .write_all(&request)
        .map_err(|error| error.to_string())?;

    let mut response = [0_u8; 4];
    stream
        .read_exact(&mut response)
        .map_err(|error| format!("VLESS outbound probe failed: {error}"))?;
    if response[0] != 0x05 || response[1] != 0x00 {
        return Err(format!("remote connection probe was rejected (SOCKS reply {})", response[1]));
    }

    // Consume the SOCKS5 bind address and port so the connection is fully drained.
    match response[3] {
        0x01 => {
            let mut rest = [0_u8; 6];
            stream.read_exact(&mut rest).map_err(|error| error.to_string())?;
        }
        0x03 => {
            let mut length = [0_u8; 1];
            stream.read_exact(&mut length).map_err(|error| error.to_string())?;
            let mut rest = vec![0_u8; usize::from(length[0]) + 2];
            stream.read_exact(&mut rest).map_err(|error| error.to_string())?;
        }
        0x04 => {
            let mut rest = [0_u8; 18];
            stream.read_exact(&mut rest).map_err(|error| error.to_string())?;
        }
        _ => return Err("local proxy returned an invalid SOCKS5 address type".to_owned()),
    }

    Ok(())
}

/// Bring up a temporary loopback proxy and verify that the VLESS outbound can
/// establish a real TCP connection before enabling TUN routes or system proxy.
fn preflight(
    profile: &VlessProfile,
    engine: &Path,
    system_runtime: bool,
) -> Result<(), GlowError> {
    let reservation = TcpListener::bind("127.0.0.1:0")?;
    let port = reservation.local_addr()?.port();
    drop(reservation);

    let mut config = profile.sing_box_config(ConnectionMode::SystemProxy);
    config["inbounds"][0]["listen_port"] = json!(port);
    config["inbounds"][0]["set_system_proxy"] = json!(false);

    let config_file = TemporaryConfig::create(&config, system_runtime)?;
    check_config(engine, &config_file)?;

    let mut child = Command::new(engine)
        .arg("run")
        .arg("-c")
        .arg(&config_file.path)
        .stdout(Stdio::null())
        .stderr(Stdio::inherit())
        .spawn()
        .map_err(|error| GlowError::EngineStart(format!("{}: {error}", engine.display())))?;

    let probe_result = (|| -> Result<(), GlowError> {
        wait_for_proxy(&mut child, port)?;

        let targets = [
            "www.cloudflare.com",
            "www.google.com",
            "example.com",
        ];
        let mut errors = Vec::new();
        for target in targets {
            match socks5_connect(port, target, 443) {
                Ok(()) => return Ok(()),
                Err(error) => errors.push(format!("{target}: {error}")),
            }
        }

        Err(GlowError::PreflightFailed(format!(
            "the VLESS outbound could not connect to any preflight target ({})",
            errors.join("; ")
        )))
    })();

    let _ = child.kill();
    let _ = child.wait();
    probe_result
}

/// Measure the VLESS route by opening a real TCP connection through a temporary
/// loopback SOCKS listener. This is a connection-latency probe, not ICMP ping.
pub fn ping_profile(
    name: &str,
    engine: &Path,
    system_profile: bool,
) -> Result<Duration, GlowError> {
    let link = read_profile(name, system_profile)?;
    let profile = VlessProfile::parse(&link)?;

    let reservation = TcpListener::bind("127.0.0.1:0")?;
    let port = reservation.local_addr()?.port();
    drop(reservation);

    let mut config = profile.sing_box_config(ConnectionMode::SystemProxy);
    config["inbounds"][0]["listen_port"] = json!(port);
    config["inbounds"][0]["set_system_proxy"] = json!(false);

    let config_file = TemporaryConfig::create(&config, false)?;
    check_config(engine, &config_file)?;

    let mut child = Command::new(engine)
        .arg("run")
        .arg("-c")
        .arg(&config_file.path)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|error| GlowError::EngineStart(format!("{}: {error}", engine.display())))?;

    let result = (|| -> Result<Duration, GlowError> {
        wait_for_proxy(&mut child, port)?;

        // Prefer stable public HTTPS endpoints by IP so a profile is not
        // marked offline merely because remote DNS is blocked or misconfigured.
        let targets = ["1.1.1.1", "8.8.8.8", "www.cloudflare.com", "example.com"];
        let mut errors = Vec::new();
        for target in targets {
            let started = Instant::now();
            match socks5_connect(port, target, 443) {
                Ok(()) => return Ok(started.elapsed()),
                Err(error) => errors.push(format!("{target}: {error}")),
            }
        }

        Err(GlowError::PreflightFailed(format!(
            "the VLESS route could not establish a TCP connection to any latency target ({})",
            errors.join("; ")
        )))
    })();

    let _ = child.kill();
    let _ = child.wait();
    result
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
    skip_preflight: bool,
) -> Result<ExitStatus, GlowError> {
    if system_runtime && mode == ConnectionMode::SystemProxy {
        return Err(GlowError::SystemProxyFromSystemService);
    }

    STOP_REQUESTED.store(false, Ordering::SeqCst);
    ctrlc::set_handler(|| {
        STOP_REQUESTED.store(true, Ordering::SeqCst);
    })
    .map_err(|error| GlowError::EngineStart(format!("could not install signal handler: {error}")))?;

    let profile = VlessProfile::parse(link)?;
    if !skip_preflight {
        preflight(&profile, engine, system_runtime)?;
    }

    let config = profile.sing_box_config(mode);
    let config_file = TemporaryConfig::create(&config, system_runtime)?;
    check_config(engine, &config_file)?;

    let mut child = Command::new(engine)
        .arg("run")
        .arg("-c")
        .arg(&config_file.path)
        .spawn()
        .map_err(|error| GlowError::EngineStart(format!("{}: {error}", engine.display())))?;
    let status = child.wait()?;

    // SIGINT/SIGTERM are caught by Glow so its Drop handlers can remove the
    // temporary config containing the VLESS UUID. The child receives the same
    // terminal/systemd signal and exits; we then reap it and clean up normally.
    if STOP_REQUESTED.load(Ordering::SeqCst) {
        return Ok(status);
    }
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
    skip_preflight: bool,
) -> Result<ExitStatus, GlowError> {
    let link = read_profile(name, system_runtime)?;
    run_link(&link, mode, engine, system_runtime, skip_preflight)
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
