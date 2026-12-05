import Foundation
import Darwin

// A disconnected console/menu-bar client must never kill the fan controller.
signal(SIGPIPE, SIG_IGN)

func printUsage() {
    print("""
    macfanctl - stepped and scheduled fan control for Apple Silicon

    Usage:
      macfanctl status [--config PATH] [--json]
      macfanctl profiles [--config PATH] [--json]
      macfanctl control --help
      macfanctl probe
      sudo macfanctl run [--config PATH] [--once] [--force]
      sudo macfanctl restore
      sudo macfanctl install [--config PATH]
      sudo macfanctl uninstall [--purge]
      sudo macfanctl watchdog [--config PATH]
      macfanctl version

    Config search: --config, then \(daemonConfigPath), then ~/.config/macfanctl/config.json
    """)
}

let argv = CommandLine.arguments
if argv.dropFirst().first == "control" { runControlCLI(Array(argv.dropFirst(2))) }
var explicitConfig: String?
var force = false
var once = false
var purge = false
var json = false
var command = "status"

var i = 1
while i < argv.count {
    let arg = argv[i]
    switch arg {
    case "--config":
        i += 1
        if i < argv.count { explicitConfig = argv[i] } else { die("--config requires a path") }
    case "--console":
        i += 1
        if i >= argv.count { die("--console requires a path") }
    case "--force": force = true
    case "--once": once = true
    case "--purge": purge = true
    case "--json": json = true
    case "--help", "-h":
        printUsage(); exit(0)
    case "--version":
        command = "version"
    default:
        if arg.hasPrefix("-") { die("unknown option: \(arg)") }
        command = arg
    }
    i += 1
}

switch command {
case "status": commandStatus(explicitConfig: explicitConfig, json: json)
case "profiles": commandProfiles(explicitConfig: explicitConfig, json: json)
case "probe": commandProbe()
case "run": commandRun(explicitConfig: explicitConfig, force: force, once: once)
case "restore": commandRestore()
case "install": commandInstall(explicitConfig: explicitConfig)
case "uninstall": commandUninstall(purge: purge)
case "watchdog": commandWatchdog(explicitConfig: explicitConfig)
case "version": commandVersion()
default:
    printUsage()
    exit(1)
}
