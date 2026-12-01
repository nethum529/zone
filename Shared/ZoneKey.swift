import Foundation

// What the user scans to leave the Zone: an NFC tag or a barcode.
// Two keys are equal only when the kind and every value are equal.
enum ZoneKey: Hashable, Sendable {
    // The tag chip ID.
    case nfc(String)
    // The barcode type and the full text of the barcode.
    // Two products with different barcodes are different keys.
    case barcode(Symbology, String)

    enum Kind: CaseIterable, Sendable {
        case nfc, barcode

        var noun: String {
            switch self {
            case .nfc: "tag"
            case .barcode: "barcode"
            }
        }
    }

    // The barcode types that Zone reads. The raw value is saved, so do not change it.
    // A book ISBN is an EAN-13 code. A UPC-A code reads as EAN-13 with a 0 in front.
    enum Symbology: String, Codable, CaseIterable, Sendable {
        case ean13, ean8, upce, code128, qr
    }

    var kind: Kind {
        switch self {
        case .nfc: .nfc
        case .barcode: .barcode
        }
    }

    // A key without a value cannot be saved.
    var isEmpty: Bool {
        switch self {
        case .nfc(let id): id.isEmpty
        case .barcode(_, let value): value.isEmpty
        }
    }
}

// An NFC key is saved as plain text, the same as before barcodes, so old saved tags still load.
// A barcode is saved with its type and its text.
extension ZoneKey: Codable {
    private enum CodingKeys: String, CodingKey { case symbology, value }

    init(from decoder: Decoder) throws {
        if let id = try? decoder.singleValueContainer().decode(String.self) {
            self = .nfc(id)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self = .barcode(
            try container.decode(Symbology.self, forKey: .symbology),
            try container.decode(String.self, forKey: .value)
        )
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .nfc(let id):
            var container = encoder.singleValueContainer()
            try container.encode(id)
        case .barcode(let symbology, let value):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(symbology, forKey: .symbology)
            try container.encode(value, forKey: .value)
        }
    }
}
