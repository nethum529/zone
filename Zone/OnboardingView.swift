import FamilyControls
import SwiftUI

// Test the key before setup. Only the final scan saves it and starts a Zone.
// A key is an NFC tag or a barcode.
struct OnboardingView: View {
    @Environment(ZoneStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = Step.ready
    @State private var scanner = TagScanner()
    @State private var scanning = false
    @State private var picking = false
    @State private var testedKey: ZoneKey?
    @State private var tagName = ""
    @State private var scanError: String?

    private enum Step { case ready, test(ZoneKey.Kind), verified, failed(TestFailure), purchase, access, profile, scan }
    private enum TestFailure { case unreadable, mismatch }
    private let amazonTags = URL(string: "https://www.amazon.com/s?k=NTAG215+NFC+tags")!

    var body: some View {
        NavigationStack {
            ZStack(alignment: .topLeading) {
                switch step {
                case .ready: ready
                case .test(let kind): testPage(kind)
                case .verified: verified
                case .failed(let reason): failed(reason)
                case .purchase: purchase
                case .access: access
                case .profile:
                    if store.hasScreenTimeAccess { profile } else { access }
                case .scan:
                    if store.hasScreenTimeAccess { scan } else { access }
                }
            }
            .transition(.opacity)
            .toolbarVisibility(.visible, for: .navigationBar)
            .toolbarBackground(Color.zoneBackground, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    switch step {
                    case .test, .verified, .failed, .purchase:
                        Button("Back") { clearTest(); go(to: .ready) }
                            .disabled(scanning)
                    case .scan:
                        Button("Back") { go(to: .profile) }
                            .disabled(scanning)
                    default: EmptyView()
                    }
                }
            }
        }
        .tint(Color.zoneBone)
        .familyActivityPicker(isPresented: $picking, selection: Binding(get: { store.selection }, set: { store.selection = $0 }))
        .onChange(of: store.hasScreenTimeAccess) { _, allowed in
            if allowed, case .access = step { go(to: .profile) }
        }
        .tagScanAlert(scanner)
        .task(id: scanning) {
            guard scanning else { return }
            if case .scan = step {
                await register()
            } else if case .test(let kind) = step {
                await testKey(kind)
            }
            scanning = false
        }
    }

    private var ready: some View {
        page("Choose your key", "Scan a key to block apps. Scan it again to leave. An NFC tag cannot be copied. A barcode on a book or a food box is free, but a photo of it also scans.") {
            secondary("I need a tag") { go(to: .purchase) }
        } rows: {
            VStack(spacing: 0) {
                plainRow(ZoneKey.Kind.nfc.title) { startTest(.nfc) }
                plainRow(ZoneKey.Kind.barcode.title) { startTest(.barcode) }
            }
        }
    }

    @ViewBuilder
    private func testPage(_ kind: ZoneKey.Kind) -> some View {
        switch kind {
        case .nfc:
            page("Test your card", "Hold one card near the top of your iPhone. This test does not block apps or change the card.") {
                Button("Scan card") { scanning = true }
                    .disabled(scanning)
            } rows: {
                VStack(spacing: 0) {
                    ZoneRow("NFC sticker or key fob", value: "") { EmptyView() }
                    ZoneRow("amiibo figure or card", value: "") { EmptyView() }
                    ZoneRow("Student or work ID", value: "") { EmptyView() }
                    ZoneRow("Transit or old hotel card", value: "") { EmptyView() }
                }
            }
        case .barcode:
            page("Test your barcode", "Point the camera at one barcode on something you keep. This test does not block apps.") {
                Button("Scan barcode") { scanning = true }
                    .disabled(scanning)
            } rows: {
                VStack(spacing: 0) {
                    ZoneRow("Book", value: "") { EmptyView() }
                    ZoneRow("Food box or can", value: "") { EmptyView() }
                    ZoneRow("QR code", value: "") { EmptyView() }
                }
            }
        }
    }

    private var verified: some View {
        let kind = testedKind
        return page(
            "This \(kind.noun) is ready",
            kind == .nfc
            ? "It read the same ID each time. Keep this tag. You will use it to leave a Zone."
            : "Keep the item with this barcode. You will use it to leave a Zone."
        ) {
            Button("Continue") { go(to: .access) }
        } rows: {
            plainRow(kind == .nfc ? "Test another card" : "Test another barcode") { startTest(kind) }
        }
    }

    private func failed(_ reason: TestFailure) -> some View {
        page(reason == .mismatch ? "This card changes its ID" : "Could not read this card",
             reason == .mismatch
             ? "This card shows a new ID at each read, so Zone cannot use it. Try another tag."
             : "Hold one card near the top of your iPhone and try again. Some cards cannot be read.") {
            Button("Try again") { startTest(.nfc) }
        } rows: {
            VStack(alignment: .leading, spacing: 12) {
                plainRow("Try another card") { startTest(.nfc) }
                Link(destination: amazonTags) { ZoneRow("Find tags on Amazon", value: "") }
                    .buttonStyle(ZoneRowStyle())
            }
        }
    }

    private var purchase: some View {
        page("A tag for about $7", "A 10-pack of NTAG215 tags is $6.99 on Amazon before shipping and tax. Prices can change. You only need one.") {
            VStack(spacing: 12) {
                Link("Find tags on Amazon", destination: amazonTags)
                secondary("I have a tag to test") { startTest(.nfc) }
            }
        }
    }

    private var access: some View {
        page("Enable app blocking", "Zone needs Screen Time access to block the apps you choose.") {
            Button(store.isRequestingAuthorization ? "Waiting for Screen Time..." : "Continue") {
                if store.hasScreenTimeAccess {
                    go(to: .profile)
                } else {
                    Task {
                        await store.requestAuthorization()
                        if store.hasScreenTimeAccess { go(to: .profile) }
                    }
                }
            }
            .disabled(store.isRequestingAuthorization)
        } rows: {
            if let error = store.authorizationError {
                Text(error).foregroundStyle(Color.zoneMute)
            }
        }
    }

    private var profile: some View {
        page("Choose your distractions", "Pick the apps you want to block. Social is a good start.") {
            Button(store.isRequestingAuthorization ? "Waiting for Screen Time..." : (store.hasBlockedItems ? "Continue" : "Choose apps")) {
                if store.hasBlockedItems { go(to: .scan) } else { openPicker() }
            }
            .disabled(store.isRequestingAuthorization)
        } rows: {
            Button(action: openPicker) { ZoneRow("Blocked apps", value: appsText(store.selection)) }
                .buttonStyle(ZoneRowStyle())
                .disabled(store.isRequestingAuthorization)
        }
    }

    private var scan: some View {
        let kind = testedKind
        return page("Scan to start", "\(scanPrompt(kind)) Scanning blocks your chosen apps. Scan again to leave.") {
            Button("Scan \(kind.noun)") { scanning = true }
                .disabled(scanning || store.isRequestingAuthorization || !store.hasBlockedItems)
        } rows: {
            TagNameForm.Field(name: $tagName, kind: kind, label: "\(kind.noun.capitalized) name", placeholder: "Optional")
            if let scanError { Text(scanError).foregroundStyle(Color.zoneMute) }
        }
    }

    private func testKey(_ kind: ZoneKey.Kind) async {
        scanner.errorMessage = nil
        // A barcode needs one read. It has no chip ID that can change.
        // On a failed read the scanner shows its error and the user stays on this page.
        if kind == .barcode {
            guard let key = await scanner.scan([.barcode], prompt: { $0.prompt("one") }), !Task.isCancelled else { return }
            testedKey = key
            go(to: .verified)
            return
        }
        // One sheet reads the card twice. Zone matches the ID, so the ID must stay the same.
        guard let ids = await scanner.scanTwice(prompt: "Hold the top of your iPhone near one card or tag.") else {
            if scanner.errorMessage != nil {
                scanner.errorMessage = nil
                clearTest()
                go(to: .failed(.unreadable))
            }
            return
        }
        guard !Task.isCancelled else { return }
        guard ids.allSatisfy({ $0 == ids[0] }), !TagReader.isRandomID(ids[0]) else { clearTest(); go(to: .failed(.mismatch)); return }
        testedKey = .nfc(ids[0])
        go(to: .verified)
    }

    private func register() async {
        guard store.hasScreenTimeAccess, store.hasBlockedItems, let testedKey else { return }
        scanError = nil
        let kind = testedKey.kind
        guard let id = await scanner.scan([kind], prompt: { scanPrompt($0) }), !Task.isCancelled else { return }
        // The type and the full text must be equal to the tested key.
        guard id == testedKey else {
            scanError = "Use the \(kind.noun) you tested. This scan does not match."
            return
        }
        do {
            let name = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
            try store.registerTag(id, name: name.isEmpty ? nil : name)
            #if DEBUG
            if store.isReplayingSetup {
                try store.finishReplay()
                return
            }
            #endif
            store.enterZone()
        } catch {
            scanner.errorMessage = error.localizedDescription
        }
    }

    private func openPicker() {
        guard store.hasScreenTimeAccess, !store.isRequestingAuthorization else { return }
        picking = true
    }

    private func clearTest() { testedKey = nil }
    private func startTest(_ kind: ZoneKey.Kind) { clearTest(); go(to: .test(kind)) }

    // The kind of the tested key. Before a test, the NFC words show.
    private var testedKind: ZoneKey.Kind { testedKey?.kind ?? .nfc }

    private func scanPrompt(_ kind: ZoneKey.Kind) -> String {
        kind == .nfc ? "Hold the top of your iPhone near the tag you tested." : "Point the camera at the barcode you tested."
    }

    private func go(to next: Step) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { step = next }
    }

    private func plainRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { ZoneRow(title, value: "") }
            .buttonStyle(ZoneRowStyle())
    }

    private func secondary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.zone(size: 16))
            .foregroundStyle(Color.zoneBone)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(.rect)
            .buttonStyle(.plain)
    }

    private func page(
        _ title: String,
        _ text: String,
        @ViewBuilder button: () -> some View,
        @ViewBuilder rows: @escaping () -> some View = { EmptyView() }
    ) -> some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ZoneTitle(title)
                    Text(text)
                        .foregroundStyle(Color.zoneMute)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 24)
                    rows()
                        .font(.zone(size: 17))
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                    Spacer(minLength: 24)
                }
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .topLeading)
            }
        }
        .safeAreaInset(edge: .bottom) {
            button()
                .buttonStyle(ZoneButtonStyle())
                .padding(24)
                .background(Color.zoneBackground)
        }
        .background(Color.zoneBackground)
    }
}
