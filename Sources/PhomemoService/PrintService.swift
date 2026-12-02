import Foundation
import PhomemoCore

/// Maps service commands onto the job queue. Printing and discovery run on the
/// queue's thread (they need Bluetooth); status answers immediately.
public struct PrintService: Sendable {
    public let queue: PrintJobQueue
    public let composer: LabelComposer
    private let status: @Sendable () -> ServiceStatus

    public init(queue: PrintJobQueue, composer: LabelComposer = LabelComposer(), status: @escaping @Sendable () -> ServiceStatus) {
        self.queue = queue
        self.composer = composer
        self.status = status
    }

    public func handle(_ command: ServiceRequest.Command, deadline: Date) -> ServiceResponse {
        switch command {
        case let .print(content, settings, selector):
            let composer = composer
            return queue.submit(deadline: deadline) { printer in
                do throws(PrintFailure) {
                    return .printed(try printer.printLabel(content, settings: settings, to: selector, composer: composer))
                } catch {
                    return .failed(error)
                }
            }
        case let .listPrinters(selector):
            return queue.submit(deadline: deadline) { printer in
                do throws(PrintFailure) {
                    return .printers(try printer.pairedPrinters(matching: selector))
                } catch {
                    return .failed(error)
                }
            }
        case .status:
            return .status(status())
        }
    }

    public var handler: ServiceServer.Handler {
        { command, deadline in handle(command, deadline: deadline) }
    }
}
