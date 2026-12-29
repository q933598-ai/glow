use std::{
    io,
    path::PathBuf,
    process::{Command, ExitCode},
};

use clap::{Parser, Subcommand, ValueEnum};
use glow_core::ConnectionMode;
use glow_daemon::{list_profiles, ping_profile, remove_profile, run_profile, save_profile, set_system_profile, validate_link};

#[derive(Debug, Clone, Copy, ValueEnum)]
enum ModeArg {
    Tun,
    SystemProxy,
}

impl From<ModeArg> for ConnectionMode {
    fn from(value: ModeArg) -> Self {
        match value {
            ModeArg::Tun => Self::Tun,
            ModeArg::SystemProxy => Self::SystemProxy,
        }
    }
}

#[derive(Debug, Parser)]
#[command(
    name = "glow",
    version,
    about = "Glow VPN client — VLESS MVP powered by sing-box"
)]
struct Cli {
    #[command(subcommand)]
    command: CommandKind,
}

#[derive(Debug, Subcommand)]
enum CommandKind {
    /// Save a VLESS share link as a private profile. Omit the link to enter it securely.
    Import {
        /// Optional VLESS link. Prefer the hidden prompt to keep it out of shell history/process arguments.
        link: Option<String>,
        /// Local profile name.
        #[arg(long, default_value = "default")]
        name: String,
        /// Store under /etc/glow/profiles for the system boot service (requires root).
        #[arg(long)]
        system: bool,
        /// Read one VLESS link from stdin (for GUI integrations; avoids putting secrets in argv).
        #[arg(long, conflicts_with = "link")]
        stdin: bool,
        /// Replace an existing profile.
        #[arg(long)]
        force: bool,
    },
    /// Connect a saved profile in the foreground. Ctrl+C disconnects.
    Connect {
        /// Profile to load.
        #[arg(long, default_value = "default")]
        profile: String,
        /// Network mode.
        #[arg(long, value_enum, default_value = "tun")]
        mode: ModeArg,
        /// Path or command name of the sing-box executable.
        #[arg(long, default_value = "sing-box")]
        engine: PathBuf,
        /// Use the system profile directory and /run/glow (for systemd).
        #[arg(long)]
        system: bool,
        /// Skip the outbound preflight check (advanced; may activate routes when the server is unreachable).
        #[arg(long)]
        skip_preflight: bool,
    },
    /// Validate a VLESS link and generated sing-box configuration without connecting.
    /// Omit the link to enter it securely.
    Validate {
        link: Option<String>,
        #[arg(long, value_enum, default_value = "tun")]
        mode: ModeArg,
        #[arg(long, default_value = "sing-box")]
        engine: PathBuf,
    },
    /// List saved profile names.
    Profiles {
        #[arg(long)]
        system: bool,
    },
    /// Delete a saved VPN profile.
    #[command(name = "remove-profile")]
    RemoveProfile {
        /// Local profile name.
        #[arg(long)]
        name: String,
        /// Delete from /etc/glow/profiles instead of the user directory (requires root).
        #[arg(long)]
        system: bool,
    },
    /// Measure latency through a saved VPN profile using a real TCP connection.
    Ping {
        /// Check one profile. Use --all to check every saved profile.
        #[arg(long, conflicts_with = "all")]
        profile: Option<String>,
        /// Check every saved profile.
        #[arg(long, conflicts_with = "profile")]
        all: bool,
        /// Read profiles from /etc/glow/profiles instead of the user directory.
        #[arg(long)]
        system: bool,
        /// Path or command name of the sing-box executable.
        #[arg(long, default_value = "sing-box")]
        engine: PathBuf,
    },
    /// Select which system profile glow.service will use the next time it starts.
    SelectSystemProfile {
        #[arg(long)]
        profile: String,
    },
    /// Enable or disable VPN autostart for the selected profile.
    Autostart {
        #[arg(long, default_value = "default")]
        profile: String,
        #[arg(long, conflicts_with = "disable")]
        enable: bool,
        #[arg(long, conflicts_with = "enable")]
        disable: bool,
    },
    /// Show whether the boot-time Glow service is active.
    Status,
    /// Stop the boot-time Glow service. Foreground sessions should be stopped with Ctrl+C.
    Stop,
    /// Check the local sing-box installation and TUN device availability.
    Doctor {
        #[arg(long, default_value = "sing-box")]
        engine: PathBuf,
    },
}

fn effective_uid() -> Option<u32> {
    let status = std::fs::read_to_string("/proc/self/status").ok()?;
    let line = status.lines().find(|line| line.starts_with("Uid:"))?;
    line.split_whitespace().nth(2)?.parse().ok()
}

fn obtain_link(link: Option<String>, stdin_mode: bool) -> Result<String, String> {
    match link {
        Some(value) => Ok(value),
        None if stdin_mode => {
            let mut value = String::new();
            io::stdin()
                .read_line(&mut value)
                .map_err(|error| format!("could not read VLESS link from stdin: {error}"))?;
            if value.trim().is_empty() {
                return Err("no VLESS link was received on stdin".to_owned());
            }
            Ok(value)
        }
        None => rpassword::prompt_password("Paste VLESS link (input hidden): ")
            .map_err(|error| format!("could not read VLESS link: {error}")),
    }
}

fn run() -> Result<(), String> {
    let cli = Cli::parse();
    match cli.command {
        CommandKind::Import {
            link,
            name,
            system,
            stdin,
            force,
        } => {
            let link = obtain_link(link, stdin)?;
            let path = save_profile(&name, &link, system, force).map_err(|error| error.to_string())?;
            println!("Saved profile '{name}' to {}", path.display());
            println!("The share link is stored as a private file; do not share it.");
        }
        CommandKind::Connect {
            profile,
            mode,
            engine,
            system,
            skip_preflight,
        } => {
            let mode: ConnectionMode = mode.into();
            if mode == ConnectionMode::Tun && effective_uid() != Some(0) {
                return Err(
                    "TUN mode needs CAP_NET_ADMIN. Run with sudo and --system, or use the systemd boot service."
                        .to_owned(),
                );
            }
            if mode == ConnectionMode::SystemProxy && system {
                return Err(
                    "System Proxy must be started inside the logged-in desktop session. Do not use --system."
                        .to_owned(),
                );
            }

            match run_profile(&profile, mode, &engine, system, skip_preflight) {
                Ok(_) => println!("Glow stopped."),
                Err(error) => return Err(error.to_string()),
            }
        }
        CommandKind::Validate { link, mode, engine } => {
            let link = obtain_link(link, false)?;
            validate_link(&link, mode.into(), &engine).map_err(|error| error.to_string())?;
            println!("VLESS link parsed and sing-box configuration validated successfully.");
        }
        CommandKind::Profiles { system } => {
            let profiles = list_profiles(system).map_err(|error| error.to_string())?;
            if profiles.is_empty() {
                println!("No profiles found.");
            } else {
                for profile in profiles {
                    println!("{profile}");
                }
            }
        }
        CommandKind::RemoveProfile { name, system } => {
            if system && effective_uid() != Some(0) {
                return Err("deleting a system profile requires administrator privileges".to_owned());
            }
            remove_profile(&name, system).map_err(|error| error.to_string())?;
            println!("Removed profile '{name}'.");
        }
        CommandKind::Ping { profile, all, system, engine } => {
            // The AngelOS TUN latency check is allowed through a narrow Polkit
            // action. Never let a caller supply an arbitrary executable path
            // when this short-lived process is running with elevated privileges.
            if effective_uid() == Some(0)
                && engine != PathBuf::from("sing-box")
                && engine != PathBuf::from("/usr/bin/sing-box")
            {
                return Err(
                    "privileged Glow latency checks only support the trusted sing-box executable"
                        .to_owned(),
                );
            }

            let targets = if all {
                list_profiles(system).map_err(|error| error.to_string())?
            } else if let Some(profile) = profile {
                vec![profile]
            } else {
                return Err("select --profile NAME or use --all".to_owned());
            };

            if targets.is_empty() {
                return Err("no saved profiles were found".to_owned());
            }

            for name in targets {
                match ping_profile(&name, &engine, system) {
                    Ok(latency) => println!("{name}\t{} ms", latency.as_millis()),
                    Err(error) => println!(
                        "{name}\tERROR\t{}",
                        error.to_string().replace('\n', " ").replace('\r', " ").replace('\t', " ")
                    ),
                }
            }
        }
        CommandKind::SelectSystemProfile { profile } => {
            if effective_uid() != Some(0) {
                return Err("selecting a system TUN profile requires administrator privileges".to_owned());
            }
            let path = set_system_profile(&profile).map_err(|error| error.to_string())?;
            println!("Selected system TUN profile '{profile}' ({})", path.display());
        }
        CommandKind::Autostart { profile, enable, disable } => {
            if effective_uid() != Some(0) {
                return Err("changing system VPN autostart requires administrator privileges".to_owned());
            }
            if enable == disable {
                return Err("choose exactly one of --enable or --disable".to_owned());
            }
            if enable {
                set_system_profile(&profile).map_err(|error| error.to_string())?;
            }
            let action = if enable { "enable" } else { "disable" };
            let output = Command::new("systemctl")
                .args([action, "glow.service"])
                .output()
                .map_err(|error| format!("could not run systemctl: {error}"))?;
            if !output.status.success() {
                let error = String::from_utf8_lossy(&output.stderr).trim().to_owned();
                return Err(if error.is_empty() {
                    format!("systemctl {action} glow.service failed")
                } else {
                    error
                });
            }
            println!("Glow system autostart {}", if enable { "enabled" } else { "disabled" });
        }
        CommandKind::Status => {
            let output = Command::new("systemctl")
                .args(["is-active", "glow.service"])
                .output()
                .map_err(|error| format!("could not run systemctl: {error}"))?;
            let state = String::from_utf8_lossy(&output.stdout).trim().to_owned();
            println!(
                "Glow system service: {}",
                if state.is_empty() { "unknown" } else { &state }
            );
            if !output.status.success() {
                println!("For a foreground session, use Ctrl+C in the terminal running 'glow connect'.");
            }
        }
        CommandKind::Stop => {
            let status = Command::new("systemctl")
                .args(["stop", "glow.service"])
                .status()
                .map_err(|error| format!("could not run systemctl: {error}"))?;
            if !status.success() {
                return Err(
                    "could not stop glow.service; try: sudo systemctl stop glow.service".to_owned(),
                );
            }
            println!("Glow system service stopped.");
        }
        CommandKind::Doctor { engine } => {
            let version = Command::new(&engine)
                .arg("version")
                .output()
                .map_err(|error| {
                    format!(
                        "{} was not found. Install sing-box first: {error}",
                        engine.display()
                    )
                })?;
            if !version.status.success() {
                return Err(format!("{} version check failed", engine.display()));
            }
            print!("{}", String::from_utf8_lossy(&version.stdout));

            if PathBuf::from("/dev/net/tun").exists() {
                println!("/dev/net/tun: available");
            } else {
                println!("/dev/net/tun: missing (TUN mode will not work)");
            }
            match effective_uid() {
                Some(0) => println!("Privileges: root"),
                Some(_) => println!("Privileges: unprivileged (TUN needs root/CAP_NET_ADMIN)"),
                None => println!("Privileges: could not determine effective UID"),
            }
        }
    }
    Ok(())
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("glow: {error}");
            ExitCode::FAILURE
        }
    }
}
