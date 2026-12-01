#if DEBUG && targetEnvironment(simulator)
import CoreNFC
import Observation
import SwiftUI

// Lets simulator tests choose a tag or a barcode for each scan.
@MainActor
@Observable
final class SimulatedTagScan {
    static let backupID = "SIMULATED-BACKUP-TAG"
    static let otherID = "SIMULATED-OTHER-TAG"
    static let randomID = "08A1B2C3"
    // Two books with different ISBN barcodes.
    static let book1 = ZoneKey.barcode(.ean13, "9780306406157")
    static let book2 = ZoneKey.barcode(.ean13, "9781861972712")
    // The text of book 1 in a different barcode type. It is a different key.
    static let book1Code128 = ZoneKey.barcode(.code128, "9780306406157")
    var prompt: String?
    private(set) var kind = ZoneKey.Kind.nfc
    private(set) var reads = 1
    private var continuation: CheckedContinuation<[ZoneKey]?, any Error>?

    func scan(_ kind: ZoneKey.Kind, prompt: String, reads: Int) async throws -> [ZoneKey]? {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            self.kind = kind
            self.reads = reads
            self.prompt = prompt
        }
    }

    // Each read returns the same key.
    func finish(_ key: ZoneKey?) {
        finish(ids: key.map { Array(repeating: $0, count: reads) })
    }

    // Each read returns a new ID, like a card in random ID mode.
    func finishChanging() {
        finish(ids: (0..<reads).map { .nfc("SIMULATED-RANDOM-\($0)") })
    }

    private func finish(ids: [ZoneKey]?) {
        let pending = continuation
        continuation = nil
        prompt = nil
        pending?.resume(returning: ids)
    }

    func fail(_ error: any Error = TagReaderError.unsupportedTag) {
        let pending = continuation
        continuation = nil
        prompt = nil
        pending?.resume(throwing: error)
    }
}

struct SimulatedTagScanPresenter: ViewModifier {
    let scan: SimulatedTagScan

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Choose a test \(scan.kind.noun)", isPresented: Binding(
                get: { scan.prompt != nil },
                set: { if !$0 { scan.finish(nil) } }
            ), titleVisibility: .visible) {
                switch scan.kind {
                case .nfc: tags
                case .barcode: barcodes
                }
                Button("Cancel", role: .cancel) { scan.finish(nil) }
            } message: {
                Text(scan.prompt ?? "")
            }
            .onDisappear { scan.finish(nil) }
    }

    @ViewBuilder private var tags: some View {
        Button("Main test tag") { scan.finish(.nfc(TagReader.simulatedTagID)) }
        Button("Backup test tag") { scan.finish(.nfc(SimulatedTagScan.backupID)) }
        Button("Other test tag") { scan.finish(.nfc(SimulatedTagScan.otherID)) }
        if scan.reads > 1 {
            Button("Changing ID test tag") { scan.finishChanging() }
            Button("Random ID test tag") { scan.finish(.nfc(SimulatedTagScan.randomID)) }
        }
        Button("Unreadable test tag") { scan.fail() }
        Button("Timed out test tag") {
            scan.fail(NSError(domain: NFCErrorDomain, code: NFCReaderError.Code.readerSessionInvalidationErrorSessionTimeout.rawValue))
        }
    }

    @ViewBuilder private var barcodes: some View {
        Button("Book 1 barcode") { scan.finish(SimulatedTagScan.book1) }
        Button("Book 2 barcode") { scan.finish(SimulatedTagScan.book2) }
        Button("Book 1 text as Code 128") { scan.finish(SimulatedTagScan.book1Code128) }
        Button("Unreadable test barcode") { scan.fail(BarcodeReaderError.unsupportedCode) }
    }
}
#endif
