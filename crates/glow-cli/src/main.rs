use std::{
    path::PathBuf,
    process::{Command, ExitCode},
};

use clap::{Parser, Subcommand, ValueEnum};
use glow_core::ConnectionMode;
use glow_daemon::{list_profiles, read_profile, run_link, run_profile, save_profile, validate_link};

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
    /// Save a VLESS share link as a private profile.
    Import {
        /// VLESS share link. It is stored with owner-only permissions.
        link: String,
        /// Local profile name.
        #[arg(long, default_value = "default")]
        name: String,
        /// Store under /etc/glow/profiles for the system boot service (requires root).
        #[arg(long)]
        system: bool,
        /// Replace an existing profile.
        #[arg(long)]
        force: bool,
    },
    /// Connect in the foreground. Ctrl+C disconnects.
    Connect {
        /// Connect directly without saving the link.
        #[arg(long, conflicts_with = "system")]
        link: Option<String>,
        /// Profile to load when --link is not supplied.
        #[arg(long, default_value = "default")]
        profile: String,
        /// Network mode.
        #[arg(long, value_enum, default_value_t = ModeArg::Tun)]
        mode: ModeArg,
        /// Path or command name of the sing-box executable.
        #[arg(long, default_value = "sing-box")]
        engine: PathBuf,
        /// Use the system profile directory and /run/glow (for systemd).
        #[arg(long)]
        system: bool,
    },
    /// Validate a VLESS link and generated sing-box configuration without connecting.
    Validate {
        link: String,
        #[arg(long, value_enum, default_value_t = ModeArg::Tun)]
        mode: ModeArg,
        #[arg(long, default_value = "sing-box")]
        engine: PathBuf,
    },
    /// List saved profile names.
    Profiles {
        #[arg(long)]
        system: bool,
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

fn run() -> Result<(), String> {
    let cli = Cli::parse();
    match cli.command {
        CommandKind::Import {
            link,
            name,
            system,
            force,
        } => {
            let path = save_profile(&name, &link, system, force).map_err(|error| error.to_string())?;
            println!("Saved profile '{name}' to {}", path.display());
            println!("The share link is stored as a private file; do not share it.");
        }
        CommandKind::Connect {
            link,
            profile,
            mode,
            engine,
            system,
        } => {
            let mode: ConnectionMode = mode.into();
            if mode == ConnectionMode::Tun && effective_uid() != Some(0) {
                return Err(
                    "TUN mode needs CAP_NET_ADMIN. Run with sudo, or use the systemd boot service."
                        .to_owned(),
                );
            }
            if mode == ConnectionMode::SystemProxy && system {
                return Err(
                    "System Proxy must be started inside the logged-in desktop session. Do not use --system."
                        .to_owned(),
                );
            }

            let result = if let Some(link) = link {
                run_link(&link, mode, &engine, system)
            } else if system {
                run_profile(&profile, mode, &engine, true)
            } else {
                let link = read_profile(&profile, false).map_err(|error| error.to_string())?;
                run_link(&link, mode, &engine, false)
            };

            match result {
                Ok(_) => println!("Glow stopped."),
                Err(error) => return Err(error.to_string()),
            }
        }
        CommandKind::Validate { link, mode, engine } => {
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
        CommandKind::Status => {
            let output = Command::new("systemctl")
                .args(["is-active", "glow.service"])
                .output()
                .map_err(|error| format!("could not run systemctl: {error}"))?;
            let state = String::from_utf8_lossy(&output.stdout).trim().to_owned();
            println!("Glow system service: {}", if state.is_empty() { "unknown" } else { &state });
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
                return Err("could not stop glow.service; try: sudo systemctl stop glow.service".to_owned());
            }
            println!("Glow system service stopped.");
        }
        CommandKind::Doctor { engine } => {
            let version = Command::new(&engine)
                .arg("version")
                .output()
                .map_err(|error| format!("{} was not found. Install sing-box first: {error}", engine.display()))?;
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
