import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

let usage = """
usage: aerogaze <command> [options]

commands:
  run         menu bar app that focuses the monitor you are looking at (default)
  calibrate   look at each monitor when prompted and save the head angles
  watch       show live head angles and the monitor they map to, on screen and in the terminal
  cameras     list the cameras aerogaze can use

options:
  --camera <name>          camera to use, matched by name (default: built-in)
  --fps <n>                frames analysed per second (default: 10)
  --dwell <seconds>        how long a new monitor must win before focusing it (default: menu setting, 0.4)
  --margin <degrees>       how much closer a new monitor must be than the current one (default: 4)
  --typing-holdoff <secs>  no switching within this long after a key press (default: 0.5)
  --settle <seconds>       calibrate: wait before sampling each monitor (default: 1.2)
  --sample <seconds>       calibrate: sampling time per monitor (default: 2)
  --overlay                run: turn the on-screen indicator on
"""

let arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.first ?? "run"
let options = Options.parse(Array(arguments.dropFirst()))

var daemon: Daemon?

switch command {
case "calibrate":
    calibrateFromCommandLine(options)
case "watch":
    daemon = Daemon(options: options, mode: .watch)
    daemon?.start()
case "run":
    daemon = Daemon(options: options, mode: .run)
    daemon?.start()
case "cameras":
    for device in HeadTracker.availableDevices() {
        print("\(device.localizedName)\t\(device.deviceType.rawValue)")
    }
case "help", "-h", "--help":
    print(usage)
default:
    fail("unknown command \(command)\n\n\(usage)")
}
