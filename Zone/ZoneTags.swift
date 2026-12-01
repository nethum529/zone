import Foundation
import Observation

enum ZoneTagError: LocalizedError, Equatable {
    case verificationRequired
    case alreadyRegistered
    case lastTag
    case emptyTag

    var errorDescription: String? {
        switch self {
        case .verificationRequired: "Scan a saved tag or barcode before making changes."
        case .alreadyRegistered: "This one is already saved. Scan a different one."
        case .lastTag: "Keep at least one, so you can leave the Zone."
        case .emptyTag: "Could not read it. Try again."
        }
    }
}

// The saved keys: NFC tags and barcodes. The first saved tags come from the old main and backup tag keys.
@MainActor
@Observable
final class ZoneTags {
    private(set) var all: [ZoneTag]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = ZoneLock.defaults) {
        self.defaults = defaults
        all = ZoneTag.load(from: defaults)
    }

    func tag(_ id: ZoneTag.ID) -> ZoneTag? {
        all.first { $0.id == id }
    }

    var kinds: [ZoneKey.Kind] { all.kinds }
    var noun: String { all.noun }

    // The key's name, or its kind and its place in the list when it has no name.
    func title(_ id: ZoneTag.ID) -> String {
        let kind = id.kind.noun.capitalized
        guard let index = all.firstIndex(where: { $0.id == id }) else { return kind }
        return all[index].name ?? "\(kind) \(index + 1)"
    }

    // An empty name removes the name.
    func rename(_ id: ZoneTag.ID, to name: String) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        all[index].name = name.isEmpty ? nil : name
        save()
    }

    var requiresVerification: Bool {
        defaults.object(forKey: ZoneLock.Keys.zonedSince) != nil
            || defaults.object(forKey: ZoneLock.Keys.relockAt) != nil
    }

    // The one check for every scan: the scanned key must be equal to a saved key.
    // For a barcode, the type and the full text must be equal.
    func contains(_ id: ZoneKey) -> Bool {
        !id.isEmpty && tag(id) != nil
    }

    func add(_ id: ZoneKey, name: String? = nil, verifiedBy savedID: ZoneKey? = nil) throws {
        try validateChange(verifiedBy: savedID)
        try validateNewTag(id)
        all.append(ZoneTag(id: id))
        if let name { rename(id, to: name) } else { save() }
    }

    // The new key keeps the old key's name and place.
    func replace(_ oldID: ZoneTag.ID, with id: ZoneKey, verifiedBy savedID: ZoneKey? = nil) throws {
        try validateChange(verifiedBy: savedID)
        try validateNewTag(id)
        guard let index = all.firstIndex(where: { $0.id == oldID }) else { return }
        all[index] = ZoneTag(id: id, name: all[index].name)
        save()
    }

    func delete(_ id: ZoneTag.ID, verifiedBy savedID: ZoneKey? = nil) throws {
        try validateChange(verifiedBy: savedID)
        guard all.count > 1 else { throw ZoneTagError.lastTag }
        all.removeAll { $0.id == id }
        save()
    }

    private func save() {
        ZoneTag.save(all, to: defaults)
    }

    private func validateChange(verifiedBy savedID: ZoneKey?) throws {
        // Read the current lock state again after each scan.
        if requiresVerification, savedID.map(contains) != true {
            throw ZoneTagError.verificationRequired
        }
    }

    private func validateNewTag(_ id: ZoneKey) throws {
        guard !id.isEmpty else { throw ZoneTagError.emptyTag }
        guard !contains(id) else { throw ZoneTagError.alreadyRegistered }
    }
}

extension ZoneKey.Kind {
    var title: String {
        switch self {
        case .nfc: "NFC tag"
        case .barcode: "Barcode"
        }
    }

    // What the scan page tells the user to do, for example "Hold your iPhone near your Zone tag."
    func prompt(_ which: String) -> String {
        switch self {
        case .nfc: "Hold your iPhone near \(which) tag."
        case .barcode: "Point the camera at \(which) barcode."
        }
    }
}
