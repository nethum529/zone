import AVFoundation
import SwiftUI
import Vision
import VisionKit

enum BarcodeReaderError: LocalizedError {
    case unavailable
    case cameraDenied
    case unsupportedCode

    var errorDescription: String? {
        switch self {
        case .unavailable: "This device cannot scan barcodes."
        case .cameraDenied: "Allow camera access for Zone in the Settings app to scan a barcode."
        case .unsupportedCode: "Zone cannot read this kind of barcode."
        }
    }
}

extension ZoneKey.Symbology {
    var vision: VNBarcodeSymbology {
        switch self {
        case .ean13: .ean13
        case .ean8: .ean8
        case .upce: .upce
        case .code128: .code128
        case .qr: .qr
        }
    }
}

// The camera page. It ends with the first barcode that the camera reads.
// The result is nil when the user closes the page.
struct BarcodeScanPage: View {
    let prompt: String
    let finish: (Result<ZoneKey?, any Error>) -> Void
    @State private var allowed = false
    // A problem that stops the scan before the camera starts. It shows on this page,
    // because an alert does not show while this page opens.
    @State private var problem: BarcodeReaderError?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                ZoneTitle("Scan barcode")
                Text(problem?.localizedDescription ?? prompt)
                    .foregroundStyle(Color.zoneMute)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
                Group {
                    if allowed {
                        BarcodeCamera(finish: finish)
                    } else {
                        Color.zoneCard
                    }
                }
                .clipShape(.zoneButton)
                .padding(24)
            }
            .background(Color.zoneBackground)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { finish(.success(nil)) }
                }
            }
            .toolbarBackground(Color.zoneBackground, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
        }
        .font(.zone(.body))
        .foregroundStyle(Color.zoneInk)
        .tint(Color.zoneBone)
        .preferredColorScheme(.dark)
        .task {
            guard DataScannerViewController.isSupported else {
                problem = .unavailable
                return
            }
            // The first scan shows the iOS camera question.
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                problem = .cameraDenied
                return
            }
            allowed = true
        }
    }
}

private struct BarcodeCamera: UIViewControllerRepresentable {
    let finish: (Result<ZoneKey?, any Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: ZoneKey.Symbology.allCases.map(\.vision))],
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        guard !scanner.isScanning else { return }
        do {
            try scanner.startScanning()
        } catch {
            context.coordinator.finish(.failure(error))
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let finish: (Result<ZoneKey?, any Error>) -> Void

        init(finish: @escaping (Result<ZoneKey?, any Error>) -> Void) {
            self.finish = finish
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in addedItems {
                dataScanner.stopScanning()
                // The key is the barcode type and the full text. Zone does not change the text.
                guard let symbology = ZoneKey.Symbology.allCases.first(where: { $0.vision == code.observation.symbology }),
                      let value = code.payloadStringValue, !value.isEmpty
                else {
                    finish(.failure(BarcodeReaderError.unsupportedCode))
                    return
                }
                finish(.success(.barcode(symbology, value)))
                return
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            finish(.failure(BarcodeReaderError.unavailable))
        }
    }
}
