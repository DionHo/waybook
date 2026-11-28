import SwiftUI
import VisionKit
import WaybookKit

/// Scans the companion's code: a pairing code starts the Wi-Fi exchange, a QR series is
/// collected until complete. Then the corrections are shown for review (ImportView).
struct PCExchangeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.scanning
    @State private var series: QRSeries?
    @State private var corrections: String?

    enum Phase: Equatable {
        case scanning, sending, failed(String)
    }

    var body: some View {
        NavigationStack {
            if let corrections {
                ImportView(text: corrections)
            } else {
                VStack(spacing: 0) {
                    if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                        QRScanner { handle($0) }
                            .ignoresSafeArea(edges: .bottom)
                    } else {
                        ContentUnavailableView("Camera not available", systemImage: "camera",
                                               description: Text("Allow Waybook to use the camera in the iPhone's Settings."))
                    }
                    status
                        .padding()
                        .frame(maxWidth: .infinity)
                        .background(.bar)
                }
                .navigationTitle("Exchange with PC")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch phase {
        case .scanning:
            if let series {
                VStack(spacing: 6) {
                    ProgressView(value: Double(series.parts.count), total: Double(series.count))
                    Text("\(series.parts.count) of \(series.count) codes")
                        .font(.footnote)
                }
            } else {
                Text("In the companion: Exchange › Show pairing code (Wi-Fi) or Show corrections as QR codes.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
            }
        case .sending:
            HStack {
                ProgressView()
                Text("Exchanging with the PC…").font(.footnote)
            }
        case .failed(let message):
            VStack(spacing: 6) {
                Text(message).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                Button("Scan again") { phase = .scanning }
            }
        }
    }

    private func handle(_ code: String) {
        guard phase == .scanning else { return }
        if let pair = PCExchange.Pair(code) {
            phase = .sending
            let log = PCExchange.log(model: model)
            Task {
                do {
                    let text = try await PCExchange.run(pair, log: log)
                    model.settings.lastPCExchange = model.now
                    corrections = text
                } catch {
                    phase = .failed(error.localizedDescription)
                }
            }
        } else if QRSeries.chunk(code) != nil {
            if var s = series, s.add(code) {
                series = s
            } else if series == nil || QRSeries.chunk(code)?.id != series?.id {
                series = QRSeries(first: code)
            }
            if let text = series?.text {
                model.settings.lastPCExchange = model.now
                corrections = text
            }
        }
    }
}

/// VisionKit's live QR scanner; reports every code it sees (a QR series changes often).
struct QRScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                isGuidanceEnabled: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onCode = onCode
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            report(addedItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            report(updatedItems)
        }

        private func report(_ items: [RecognizedItem]) {
            for item in items {
                if case .barcode(let barcode) = item, let text = barcode.payloadStringValue {
                    onCode(text)
                }
            }
        }
    }
}
