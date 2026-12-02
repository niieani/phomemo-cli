import Darwin
import Foundation

// Phomemo Printer.app's main executable.
//
// - Opened by the user (Finder, `open -a "Phomemo Printer"`, no arguments): registers the
//   bundled LaunchAgent as a login item and (re)starts it, then exits.
// - Launched by launchd with `--serve`: runs the print service.
// - `--unregister`: removes the login item.

let arguments = Array(CommandLine.arguments.dropFirst())

switch arguments.first {
case nil:
    exit(LoginItem.registerAndReport())
case "--serve":
    let socket: String? = arguments.count == 3 && arguments[1] == "--socket" ? arguments[2] : nil
    guard arguments.count == 1 || socket != nil else {
        FileHandle.standardError.write(Data("usage: PhomemoPrinterApp --serve [--socket PATH]\n".utf8))
        exit(EX_USAGE)
    }
    ServiceRunner.run(socketPath: socket)
case "--unregister":
    exit(LoginItem.unregisterAndReport())
default:
    FileHandle.standardError.write(Data("usage: PhomemoPrinterApp [--serve [--socket PATH] | --unregister]\n".utf8))
    exit(EX_USAGE)
}
