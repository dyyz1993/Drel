import Foundation

/// JSON Schema text for an interface, rendered from the parameter table.
/// Lives in its own file so `SDKLabView.swift` stays within its
/// architecture-lint line baseline.
enum SDKLabSchema {
    private static let errorFields: [SDKLabInterface.Parameter] = [
        .init(name: "code", type: "integer", required: true, defaultValue: nil, description: "HTTP 状态码或宿主错误码", options: nil),
        .init(name: "message", type: "string", required: true, defaultValue: nil, description: "错误说明", options: nil),
    ]

    static func text(for interface: SDKLabInterface) -> String {
        var definitions: [String: Any] = [
            "Error": schemaObject(for: errorFields, title: "\(interface.id)Error")
        ]
        definitions["Input"] = schemaObject(for: interface.parameters, title: "\(interface.id)Input")
        definitions["Output"] = schemaObject(for: interface.outputSchemaFields, title: "\(interface.id)Output")
        if !interface.eventSchemaFields.isEmpty {
            definitions["Event"] = schemaObject(for: interface.eventSchemaFields, title: "\(interface.id)Event")
        }

        var rootProperties: [String: Any] = [
            "input": ["$ref": "#/$defs/Input"],
            "output": ["$ref": "#/$defs/Output"],
            "error": ["$ref": "#/$defs/Error"],
        ]
        var rootRequired = ["input", "output", "error"]
        if !interface.eventSchemaFields.isEmpty {
            rootProperties["event"] = ["$ref": "#/$defs/Event"]
            rootRequired.append("event")
        }

        let schema: [String: Any] = [
            "$schema": "https://json-schema.org/draft/2020-12/schema",
            "title": "\(interface.id)Contract",
            "type": "object",
            "properties": rootProperties,
            "required": rootRequired,
            "additionalProperties": false,
            "$defs": definitions,
        ]
        let data = (try? JSONSerialization.data(withJSONObject: schema, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static func schemaObject(for fields: [SDKLabInterface.Parameter], title: String) -> [String: Any] {
        var properties: [String: Any] = [:]
        var required: [String] = []
        for field in fields {
            var schemaField: [String: Any] = [:]
            if let options = field.options {
                // A numeric enumeration is a number with a fixed set of values.
                let numeric = ["integer", "number"].contains(field.type)
                schemaField["type"] = numeric ? field.type : "string"
                schemaField["enum"] = numeric ? options.compactMap(Double.init) : options
            } else {
                switch field.type {
                case "integer": schemaField["type"] = "integer"
                case "number": schemaField["type"] = "number"
                case "boolean": schemaField["type"] = "boolean"
                case "array": schemaField["type"] = "array"
                case "object": schemaField["type"] = "object"
                default: schemaField["type"] = "string"
                }
            }
            if !field.description.isEmpty { schemaField["description"] = field.description }
            properties[field.name] = schemaField
            if field.required { required.append(field.name) }
        }
        return [
            "title": title,
            "type": "object",
            "properties": properties,
            "required": required,
            "additionalProperties": false,
        ]
    }
}
