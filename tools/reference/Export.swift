// Compile with the same Foundation-only sources that back the in-app SDK Lab.
// Export wire contracts, never the current device's permissions or build flags.
import Foundation

@main
enum Export {
    struct Field: Encodable {
        let name: String
        let type: String
        let required: Bool
        let description: String
        let options: [String]?
        let defaultValue: String?

        init(_ field: SDKLabInterface.Parameter) {
            name = field.name
            type = field.type
            required = field.required
            description = field.description
            options = field.options
            defaultValue = field.defaultValue
        }
    }

    struct Example: Encodable {
        let id: String
        let name: String
        let path: String
    }

    struct Entry: Encodable {
        let id: String
        let name: String
        let category: String
        let symbol: String
        let summary: String
        let hostSupport: String
        let version: String
        let usage: String
        let returns: String
        let parameters: [Field]
        let output: [Field]
        let events: [Field]
        let examples: [Example]

        init(_ entry: SDKLabInterface) {
            id = entry.id
            name = entry.name
            category = entry.category.rawValue
            symbol = entry.symbol
            summary = entry.summary
            hostSupport = entry.hostSupport
            version = entry.version
            usage = entry.usage
            returns = entry.returns
            parameters = entry.parameters.map(Field.init)
            output = entry.outputSchemaFields.map(Field.init)
            events = entry.eventSchemaFields.map(Field.init)
            examples = SDKLabExampleApps.apps(for: entry.id).map {
                Example(id: $0.id, name: $0.name, path: $0.url.path)
            }
        }
    }

    static func main() throws {
        let entries = SDKLabCatalog.interfaces().filter { $0.kind == .javascript }
        let bytes = try JSONEncoder().encode(entries.map(Entry.init))
        FileHandle.standardOutput.write(bytes)
    }
}
