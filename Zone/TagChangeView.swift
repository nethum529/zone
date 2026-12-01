import SwiftUI

struct TagChangeView: View {
    let action: TagChange
    let tags: ZoneTags
    @Environment(\.dismiss) private var dismiss
    @State private var scanner = TagScanner()
    @State private var phase: Phase
    @State private var verifiedID: ZoneKey?
    // The key that the name step names.
    @State private var newID: ZoneKey?
    @State private var scanning = false

    private enum Phase { case verify, change, name }

    init(action: TagChange, tags: ZoneTags) {
        self.action = action
        self.tags = tags
        _phase = State(initialValue: tags.requiresVerification ? .verify : .change)
    }

    var body: some View {
        NavigationStack {
            if phase == .name, let newID {
                TagNameForm(kind: newID.kind, name: tags.tag(newID)?.name) { tags.rename(newID, to: $0) } done: { dismiss() }
                    .toolbarBackground(Color.zoneBackground, for: .navigationBar)
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                scanPage
            }
        }
        .font(.zone(.body))
        .tint(Color.zoneBone)
        .preferredColorScheme(.dark)
        .tagScanAlert(scanner)
        .task(id: scanning) {
            guard scanning else { return }
            await scanOrRemove()
            scanning = false
        }
    }

    private var scanPage: some View {
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ZoneTitle(title)
                        Text(detail)
                            .font(.zone(.body))
                            .foregroundStyle(Color.zoneMute)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 24)
                        Spacer(minLength: 24)
                    }
                    .frame(minHeight: geometry.size.height, alignment: .topLeading)
                }
            }
            .safeAreaInset(edge: .bottom) {
                scanButton
                    .buttonStyle(ZoneButtonStyle())
                    .disabled(scanning)
                    .accessibilityIdentifier("tag-change-primary")
                    .padding(24)
                    .background(Color.zoneBackground)
            }
            .background(Color.zoneBackground)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .toolbarBackground(Color.zoneBackground, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
    }

    private var title: String {
        switch phase {
        case .verify: "Scan a saved \(tags.noun)"
        case .change, .name: action.title
        }
    }

    private var detail: String {
        switch phase {
        case .verify:
            "Use any saved \(tags.noun) to allow this change."
        case .change, .name:
            switch action {
            case .add: "Scan a new NFC tag or a new barcode."
            case .replace(let id): id.kind.prompt("the new")
            case .delete: "Your other \(tags.noun)s will still work."
            }
        }
    }

    private var buttonTitle: String {
        switch phase {
        case .verify: "Scan"
        case .change, .name: action.isDelete ? "Delete" : "Scan"
        }
    }

    private var scanButton: some View {
        Button(buttonTitle) { scanning = true }
    }

    private func scanOrRemove() async {
        if phase == .verify {
            guard let id = await scanner.scan(tags.kinds, prompt: { $0.prompt("a saved") }),
                  !Task.isCancelled else { return }
            guard tags.contains(id) else {
                scanner.errorMessage = "This \(id.kind.noun) is not saved. Use a saved \(id.kind.noun)."
                return
            }
            verifiedID = id
            phase = .change
            return
        }

        do {
            switch action {
            case .delete(let id):
                try tags.delete(id, verifiedBy: verifiedID)
            case .add:
                // A new key can be of each kind.
                guard let id = await scanNew(ZoneKey.Kind.allCases) else { return }
                try tags.add(id, verifiedBy: verifiedID)
                newID = id
            case .replace(let oldID):
                // The new key is of the same kind, because it keeps the name and the place.
                guard let id = await scanNew([oldID.kind]) else { return }
                try tags.replace(oldID, with: id, verifiedBy: verifiedID)
                newID = id
            }
            verifiedID = nil
            // A new key gets a name next. A deleted key has nothing to name.
            if action.isDelete { dismiss() } else { phase = .name }
        } catch {
            if error as? ZoneTagError == .verificationRequired {
                verifiedID = nil
                phase = .verify
            }
            scanner.errorMessage = error.localizedDescription
        }
    }

    private func scanNew(_ kinds: [ZoneKey.Kind]) async -> ZoneKey? {
        guard let id = await scanner.scan(kinds, prompt: { $0.prompt("the new") }), !Task.isCancelled else { return nil }
        return id
    }
}
