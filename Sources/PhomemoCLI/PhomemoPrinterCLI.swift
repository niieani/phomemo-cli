import ArgumentParser
import PhomemoCore

@main
struct PhomemoPrinterCLI: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "phomemo-printer",
        abstract: "Print labels on Phomemo M02 printers.",
        discussion: """
        By default commands go through the Phomemo Printer service (Phomemo Printer.app), \
        which owns the Bluetooth connection and permission. Pass --direct to talk to the \
        printer over Bluetooth from this process instead; macOS then asks for Bluetooth \
        permission on behalf of whatever app launched the command.
        """,
        version: PhomemoVersion.current,
        subcommands: [PrintCommand.self, ListCommand.self, StatusCommand.self, EncodeCommand.self]
    )
}
