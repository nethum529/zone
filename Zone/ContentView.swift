import CoreNFC
import FamilyControls
import SwiftUI

struct ContentView: View {
    @Environment(ZoneStore.self) private var store

    var body: some View {
        Group {
            // The first run ends with the tag scan.
            if showsMain {
                MainView()
            } else {
                OnboardingView()
            }
        }
        .font(.zone(.body))
        .foregroundStyle(Color.zoneInk)
        .preferredColorScheme(.dark)
        .task { await store.watchAuthorization() }
        .syncsLockScreen(zonedSince: store.zonedSince)
    }

    private var showsMain: Bool {
        #if DEBUG
        if store.isReplayingSetup { return false }
        #endif
        return store.hasScreenTimeAccess && store.hasTag
    }
}

private enum ZoneTab: CaseIterable {
    case home, analytics, settings

    var title: String {
        switch self {
        case .home: "Home"
        case .analytics: "Analytics"
        case .settings: "Settings"
        }
    }
}

// Three words at the bottom, a little inside the page edges. The current tab is in ink.
private struct ZoneTabBar: View {
    @Binding var tab: ZoneTab

    var body: some View {
        HStack {
            ForEach(ZoneTab.allCases, id: \.self) { item in
                if item != .home { Spacer() }
                Button(item.title) { tab = item }
                    .foregroundStyle(item == tab ? Color.zoneInk : Color.zoneMute)
                    .frame(height: 48)
                    .contentShape(.rect)
                    .accessibilityAddTraits(item == tab ? .isSelected : [])
            }
        }
        .font(.zone(size: 17, weight: .semibold))
        .buttonStyle(.plain)
        .padding(.horizontal, 44)
        .background(Color.zoneBackground)
    }
}

private struct MainView: View {
    @Environment(ZoneStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = ZoneTab.home

    var body: some View {
        // The system tab bar is hidden. ZoneTabBar replaces it, and TabView keeps each tab's state.
        TabView(selection: $tab) {
            Tab(value: .home) { withBar(HomeView()) }
            Tab(value: .analytics) { withBar(AnalyticsView()) }
            Tab(value: .settings) { withBar(SettingsView()) }
        }
        .modifier(ScheduleRefresh())
        .onChange(of: scenePhase) {
            if scenePhase == .active { store.refresh() }
        }
        .task(id: store.relockAt) {
            // Lock on time when the app is open.
            guard let relockAt = store.relockAt else { return }
            try? await Task.sleep(for: .seconds(max(0, relockAt.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            withAnimation { store.refresh() }
        }
    }

    // An inset on the TabView does not reach the tabs, so each tab gets its own bar.
    private func withBar(_ content: some View) -> some View {
        content
            .toolbarVisibility(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                ZoneTabBar(tab: $tab)
            }
    }
}

// Scans a key, an NFC tag or a barcode, and shows what went wrong, if anything.
@MainActor
@Observable
final class TagScanner {
    var errorMessage: String?
    // The kinds the user chooses from now. The choice page shows while this is set.
    private(set) var choices: KindChoice?
    // The camera page shows while this is set.
    private(set) var barcodeScan: BarcodeScan?
    private let reader = TagReader()
    private var isScanning = false
    private var choice: CheckedContinuation<ZoneKey.Kind?, Never>?
    private var barcode: CheckedContinuation<Result<ZoneKey?, any Error>, Never>?
    #if DEBUG && targetEnvironment(simulator)
    let simulatedScan = SimulatedTagScan()
    #endif

    struct KindChoice: Identifiable {
        let id = UUID()
        let kinds: [ZoneKey.Kind]
    }

    struct BarcodeScan: Identifiable {
        let id = UUID()
        let prompt: String
    }

    // Scans one key of one of the given kinds. With two kinds, the user chooses the kind first.
    // Returns nil when the scan failed or the user closed the scan page.
    func scan(_ kinds: [ZoneKey.Kind], prompt: (ZoneKey.Kind) -> String) async -> ZoneKey? {
        // A second tap while a scan runs does nothing.
        guard !isScanning else { return nil }
        isScanning = true
        defer { isScanning = false }
        guard let kind = kinds.count > 1 ? await choose(from: kinds) : kinds.first else { return nil }
        switch kind {
        case .nfc:
            return await readTag(prompt: prompt(kind), reads: 1, reportTimeout: false)?.first.map { .nfc($0) }
        case .barcode:
            return await readBarcode(prompt: prompt(kind))
        }
    }

    // Reads an NFC tag twice in one sheet. Card tests also report a timeout.
    func scanTwice(prompt: String) async -> [String]? {
        guard !isScanning else { return nil }
        isScanning = true
        defer { isScanning = false }
        return await readTag(prompt: prompt, reads: 2, reportTimeout: true)
    }

    func choose(_ kind: ZoneKey.Kind?) {
        let pending = choice
        choice = nil
        choices = nil
        pending?.resume(returning: kind)
    }

    func finishBarcode(_ result: Result<ZoneKey?, any Error>) {
        let pending = barcode
        barcode = nil
        barcodeScan = nil
        pending?.resume(returning: result)
    }

    private func choose(from kinds: [ZoneKey.Kind]) async -> ZoneKey.Kind? {
        await withCheckedContinuation { continuation in
            choice = continuation
            choices = KindChoice(kinds: kinds)
        }
    }

    private func readTag(prompt: String, reads: Int, reportTimeout: Bool) async -> [String]? {
        do {
            #if DEBUG && targetEnvironment(simulator)
            return try await simulatedScan.scan(.nfc, prompt: prompt, reads: reads)?.map {
                if case .nfc(let id) = $0 { id } else { "" }
            }
            #else
            return try await reader.scan(prompt: prompt, reads: reads)
            #endif
        } catch {
            // Closing the sheet does not report an error. Card tests also need to report a timeout.
            if let nfcError = error as? NFCReaderError,
               nfcError.code == .readerSessionInvalidationErrorUserCanceled
                || (nfcError.code == .readerSessionInvalidationErrorSessionTimeout && !reportTimeout) {
                return nil
            }
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func readBarcode(prompt: String) async -> ZoneKey? {
        do {
            #if DEBUG && targetEnvironment(simulator)
            return try await simulatedScan.scan(.barcode, prompt: prompt, reads: 1)?.first
            #else
            return try await withCheckedContinuation { continuation in
                barcode = continuation
                barcodeScan = BarcodeScan(prompt: prompt)
            }.get()
            #endif
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}

extension View {
    func tagScanAlert(_ scanner: TagScanner) -> some View {
        alert("Zone", isPresented: .constant(scanner.errorMessage != nil)) {
            Button("OK") { scanner.errorMessage = nil }
        } message: {
            Text(scanner.errorMessage ?? "")
        }
        .sheet(item: Binding(
            get: { scanner.choices },
            set: { if $0 == nil { scanner.choose(nil) } }
        )) { choice in
            KeyKindSheet(kinds: choice.kinds) { scanner.choose($0) }
        }
        .sheet(item: Binding(
            get: { scanner.barcodeScan },
            set: { if $0 == nil { scanner.finishBarcode(.success(nil)) } }
        )) { scan in
            BarcodeScanPage(prompt: scan.prompt) { scanner.finishBarcode($0) }
        }
        // A page that goes away ends its scan.
        .onDisappear {
            scanner.choose(nil)
            scanner.finishBarcode(.success(nil))
        }
        #if DEBUG && targetEnvironment(simulator)
        .modifier(SimulatedTagScanPresenter(scan: scanner.simulatedScan))
        #endif
    }
}

// The user chooses what to scan. The page has the look of the other choice pages.
private struct KeyKindSheet: View {
    let kinds: [ZoneKey.Kind]
    let choose: (ZoneKey.Kind?) -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZoneTitle("What do you scan?")
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(kinds, id: \.self) { kind in
                            Button { choose(kind) } label: { ZoneRow(kind.title, value: "") }
                        }
                    }
                    .buttonStyle(ZoneRowStyle())
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                }
            }
            .schedulePage()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { choose(nil) }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
