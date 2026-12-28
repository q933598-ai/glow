use clap::{Parser, Subcommand};

#[derive(Debug, Parser)]
#[command(name = "glow", version, about = "Glow VPN client — early development")]
struct Cli {
    #[command(subcommand)]
    command: Option<Command>,
}

#[derive(Debug, Subcommand)]
enum Command {
    /// Show current VPN connection state.
    Status,
    /// Connect using the selected or specified profile.
    On { profile: Option<String> },
    /// Disconnect the VPN.
    Off,
    /// Print available profiles.
    Profiles,
    /// Refresh subscription profiles.
    Update,
    /// Run basic diagnostics.
    Doctor,
}

fn main() {
    let cli = Cli::parse();
    match cli.command {
        None => println!("Glow is under development. Run glow --help for planned commands."),
        Some(command) => {
            eprintln!("Glow daemon/IPC is not implemented yet; command {command:?} is currently unavailable.");
            std::process::exit(2);
        }
    }
}
