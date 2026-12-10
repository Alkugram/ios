import Foundation
import GZip
import TelegramApi
import TelegramCore

/// AlkuGram: encodes and decodes Telegram API objects as JSON, from the layer-236 scheme (`AlkuGramTLScheme`, a copy of `TelegramApi/swift_scheme.tl`).
/// A request is `{"_": "messages.sendMessage", "peer": …, "message": "…"}`. Longs are strings when they do not
/// fit in a 53-bit integer, and are accepted as either strings or numbers.
enum AlkuGramTL {
    struct Failure: Error {
        let text: String
    }

    static let vectorId = Int32(bitPattern: 0x1cb5c415)
    static let boolTrueId = Int32(bitPattern: 0x997275b5)
    static let boolFalseId = Int32(bitPattern: 0xbc799737)

    indirect enum Kind {
        case int
        case long
        case int128
        case int256
        case double
        case string
        case bytes
        case flags
        case bool
        case trueFlag
        case vector(Kind)
        case object(String)
        case generic
    }

    struct Field {
        var name: String
        var flagField: String?
        var flagBit: Int?
        var kind: Kind
    }

    struct Constructor {
        var name: String
        var id: Int32
        var fields: [Field]
        var result: String
        var isFunction: Bool
    }

    final class Schema {
        var byName: [String: Constructor] = [:]
        var byId: [Int32: Constructor] = [:]
        var byResult: [String: [Constructor]] = [:]
    }

    private static let schemaBox: Schema? = loadSchema()

    /// AlkuGram plugins: the TL name and result type behind an Android `TLRPC` class name, e.g.
    /// `TL_contacts_resolveUsername` -> `contacts.resolveUsername` returning `contacts.ResolvedPeer`.
    static func androidClassInfo(_ javaName: String) -> [String: Any]? {
        guard let schema = schemaBox else {
            return nil
        }
        var base = javaName.hasPrefix("TL_") ? String(javaName.dropFirst(3)) : javaName
        if let layer = base.range(of: "_layer") {
            base = String(base[..<layer.lowerBound])
        }
        var candidates: [String] = []
        if let underscore = base.firstIndex(of: "_") {
            candidates.append(base.replacingCharacters(in: underscore ... underscore, with: "."))
        }
        candidates.append(base)
        for name in candidates {
            if let constructor = schema.byName[name] {
                // Java initializes every vector field to an empty list; empty optional ones are not sent.
                var vectors: [String] = []
                var optionalVectors: [String] = []
                for field in constructor.fields {
                    if case .vector = field.kind {
                        vectors.append(field.name)
                        if field.flagField != nil {
                            optionalVectors.append(field.name)
                        }
                    }
                }
                return ["name": constructor.name, "type": constructor.result, "function": constructor.isFunction, "vectors": vectors, "optionalVectors": optionalVectors]
            }
        }
        return nil
    }

    static func invokeBuffer(_ value: Any) throws -> (name: String, buffer: Buffer, result: Kind) {
        guard let schema = schemaBox else {
            throw Failure(text: "SCHEMA")
        }
        guard let object = dictionary(value), let name = object["_"] as? String, let constructor = schema.byName[name] else {
            throw Failure(text: "UNKNOWN_METHOD")
        }
        guard constructor.isFunction else {
            throw Failure(text: "NOT_A_METHOD")
        }
        let buffer = Buffer()
        try writeConstructor(constructor, object: object, schema: schema, buffer: buffer)
        return (name, buffer, kind(body: constructor.result))
    }

    static func readResult(_ buffer: Buffer, kind: Kind) -> Any? {
        guard let schema = schemaBox else {
            return nil
        }
        let reader = BufferReader(buffer)
        return read(kind, schema: schema, reader: reader)
    }

    // MARK: - Schema

    private static func loadSchema() -> Schema? {
        guard let data = Data(base64Encoded: AlkuGramTLScheme.gzippedBase64), let unzipped = TGGUnzipData(data, 4_000_000), let text = String(data: unzipped, encoding: .utf8) else {
            Logger.shared.log("AlkuGramTL", "scheme did not decode")
            return nil
        }
        let schema = Schema()
        var isFunction = false
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(rawLine)
            if let comment = line.range(of: "//") {
                line = String(line[..<comment.lowerBound])
            }
            line = line.trimmingCharacters(in: .whitespaces)
            if line == "---functions---" {
                isFunction = true
                continue
            }
            if line == "---types---" {
                isFunction = false
                continue
            }
            guard line.hasSuffix(";"), line.contains("#") else {
                continue
            }
            line.removeLast()
            guard let constructor = parseConstructor(line, isFunction: isFunction), constructor.name != "vector" else {
                continue
            }
            schema.byName[constructor.name] = constructor
            schema.byId[constructor.id] = constructor
            schema.byResult[constructor.result, default: []].append(constructor)
        }
        if schema.byName["messages.sendMessage"]?.id != -17526942 {
            Logger.shared.log("AlkuGramTL", "scheme does not match the app's layer")
            return nil
        }
        return schema
    }

    private static func parseConstructor(_ line: String, isFunction: Bool) -> Constructor? {
        guard let equals = line.lastIndex(of: "=") else {
            return nil
        }
        let result = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        let left = line[..<equals].trimmingCharacters(in: .whitespaces)
        guard let hash = left.firstIndex(of: "#") else {
            return nil
        }
        let name = String(left[..<hash])
        var rest = left[left.index(after: hash)...]
        var hex = ""
        while let character = rest.first, character.isHexDigit {
            hex.append(character)
            rest = rest.dropFirst()
        }
        guard let rawId = UInt32(hex, radix: 16) else {
            return nil
        }
        var fieldsText = rest.trimmingCharacters(in: .whitespaces)
        while fieldsText.hasPrefix("{"), let end = fieldsText.firstIndex(of: "}") {
            fieldsText = fieldsText[fieldsText.index(after: end)...].trimmingCharacters(in: .whitespaces)
        }
        var fields: [Field] = []
        for token in splitFields(fieldsText) {
            guard let colon = token.firstIndex(of: ":") else {
                continue
            }
            let fieldName = String(token[..<colon])
            let rawType = String(token[token.index(after: colon)...])
            let (flagField, flagBit, kind) = parseTyped(rawType)
            fields.append(Field(name: fieldName, flagField: flagField, flagBit: flagBit, kind: kind))
        }
        return Constructor(name: name, id: Int32(bitPattern: rawId), fields: fields, result: result, isFunction: isFunction)
    }

    private static func splitFields(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for character in text {
            if character == "<" {
                depth += 1
                current.append(character)
            } else if character == ">" {
                depth = max(0, depth - 1)
                current.append(character)
            } else if character == " ", depth == 0 {
                if !current.isEmpty {
                    parts.append(current)
                    current = ""
                }
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty {
            parts.append(current)
        }
        return parts
    }

    private static func parseTyped(_ raw: String) -> (String?, Int?, Kind) {
        if let match = raw.range(of: #"^([A-Za-z_][A-Za-z0-9_]*)\.(\d+)\?"#, options: .regularExpression) {
            let prefix = String(raw[match])
            let parts = prefix.dropLast().split(separator: ".")
            let bit = Int(parts.count == 2 ? parts[1] : "")
            return (parts.first.map(String.init), bit, kind(body: String(raw[match.upperBound...])))
        }
        return (nil, nil, kind(body: raw))
    }

    private static func kind(body: String) -> Kind {
        if body.hasPrefix("Vector<") || body.hasPrefix("vector<"), body.hasSuffix(">") {
            let inner = String(body.dropFirst(body.hasPrefix("Vector<") ? 7 : 7).dropLast())
            return .vector(kind(body: inner))
        }
        switch body {
        case "int", "#":
            return body == "#" ? .flags : .int
        case "long":
            return .long
        case "int128":
            return .int128
        case "int256":
            return .int256
        case "double":
            return .double
        case "string":
            return .string
        case "bytes":
            return .bytes
        case "Bool":
            return .bool
        case "true", "True":
            return .trueFlag
        case "!X":
            return .generic
        default:
            return .object(body)
        }
    }

    // MARK: - Write

    private static func writeConstructor(_ constructor: Constructor, object: [String: Any], schema: Schema, buffer: Buffer) throws {
        buffer.appendInt32(constructor.id)
        var flags: [String: Int32] = [:]
        for field in constructor.fields where field.kind.isFlags == false {
            guard let bit = field.flagBit, let flagField = field.flagField else {
                continue
            }
            if isPresent(object[field.name], kind: field.kind) {
                flags[flagField, default: 0] |= Int32(truncatingIfNeeded: 1 << bit)
            }
        }
        for field in constructor.fields where field.kind.isFlags {
            var word = flags[field.name] ?? 0
            if let explicit = object[field.name], let value = integer(explicit), value >= 0, value <= Int64(Int32.max) {
                word |= Int32(value)
            }
            flags[field.name] = word
        }
        for field in constructor.fields {
            if field.kind.isFlags {
                buffer.appendInt32(flags[field.name] ?? 0)
                continue
            }
            let bitSet = field.flagBit.map { bit in (flags[field.flagField ?? ""] ?? 0) & Int32(truncatingIfNeeded: 1 << bit) != 0 } ?? true
            if !bitSet {
                continue
            }
            if field.kind.isTrueFlag {
                continue
            }
            var fieldValue = object[field.name]
            if fieldValue == nil, field.name == "random_id", field.kind.isLong {
                fieldValue = String(Int64.random(in: 1 ..< Int64.max))
            }
            guard let fieldValue, !(fieldValue is NSNull) else {
                throw Failure(text: "MISSING_\(field.name)")
            }
            try write(fieldValue, kind: field.kind, schema: schema, buffer: buffer)
        }
    }

    private static func write(_ value: Any, kind: Kind, schema: Schema, buffer: Buffer) throws {
        switch kind {
        case .int:
            guard let number = integer(value) else {
                throw Failure(text: "BAD_INT")
            }
            buffer.appendInt32(Int32(truncatingIfNeeded: number))
        case .long:
            guard let number = integer(value) else {
                throw Failure(text: "BAD_LONG")
            }
            buffer.appendInt64(number)
        case .int128:
            try writeWide(value, bytes: 16, buffer: buffer)
        case .int256:
            try writeWide(value, bytes: 32, buffer: buffer)
        case .double:
            guard let number = value as? NSNumber else {
                throw Failure(text: "BAD_DOUBLE")
            }
            buffer.appendDouble(number.doubleValue)
        case .string:
            guard let text = value as? String else {
                throw Failure(text: "BAD_STRING")
            }
            writeData(Data(text.utf8), buffer: buffer)
        case .bytes:
            guard let text = value as? String, let data = Data(base64Encoded: text) else {
                throw Failure(text: "BAD_BYTES")
            }
            writeData(data, buffer: buffer)
        case .flags:
            guard let number = integer(value) else {
                throw Failure(text: "BAD_FLAGS")
            }
            buffer.appendInt32(Int32(truncatingIfNeeded: number))
        case .bool:
            buffer.appendInt32(isTruthy(value) ? boolTrueId : boolFalseId)
        case .trueFlag:
            break
        case let .vector(element):
            guard let items = array(value) else {
                throw Failure(text: "BAD_VECTOR")
            }
            buffer.appendInt32(vectorId)
            buffer.appendInt32(Int32(items.count))
            for item in items {
                try write(item, kind: element, schema: schema, buffer: buffer)
            }
        case let .object(typeName):
            try writeObject(value, typeName: typeName, schema: schema, buffer: buffer)
        case .generic:
            try writeObject(value, typeName: "X", schema: schema, buffer: buffer)
        }
    }

    private static func writeObject(_ value: Any, typeName: String, schema: Schema, buffer: Buffer) throws {
        if let text = value as? String, let constructor = schema.byName[text] ?? schema.byResult[typeName]?.first(where: { $0.name == text }) {
            try writeConstructor(constructor, object: ["_": constructor.name], schema: schema, buffer: buffer)
            return
        }
        guard var object = dictionary(value) else {
            throw Failure(text: "BAD_OBJECT")
        }
        let name = object["_"] as? String
        let constructor: Constructor?
        if let name {
            constructor = schema.byName[name]
        } else if let only = schema.byResult[typeName], only.count == 1 {
            constructor = only[0]
            object["_"] = only[0].name
        } else {
            constructor = nil
        }
        guard let constructor else {
            throw Failure(text: "UNKNOWN_CONSTRUCTOR")
        }
        try writeConstructor(constructor, object: object, schema: schema, buffer: buffer)
    }

    private static func writeWide(_ value: Any, bytes: Int, buffer: Buffer) throws {
        guard let text = value as? String else {
            throw Failure(text: "BAD_INT128")
        }
        var hex = text
        if hex.hasPrefix("0x") {
            hex = String(hex.dropFirst(2))
        }
        guard hex.count <= bytes * 2, hex.allSatisfy({ $0.isHexDigit }) else {
            throw Failure(text: "BAD_INT128")
        }
        hex = String(repeating: "0", count: bytes * 2 - hex.count) + hex
        var decoded = [UInt8]()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else {
                throw Failure(text: "BAD_INT128")
            }
            decoded.append(byte)
            index = next
        }
        decoded.reverse()
        decoded.withUnsafeBytes { raw in
            buffer.appendBytes(raw.baseAddress!, length: UInt(decoded.count))
        }
    }

    // MARK: - Read

    private static func read(_ kind: Kind, schema: Schema, reader: BufferReader) -> Any? {
        switch kind {
        case .int:
            return reader.readInt32().map { Int($0) }
        case .long:
            return reader.readInt64().map { jsonLong($0) }
        case .int128:
            return readWide(16, reader: reader)
        case .int256:
            return readWide(32, reader: reader)
        case .double:
            return reader.readDouble()
        case .string:
            guard let bytes = parseBytes(reader) else {
                return nil
            }
            return String(data: bytes.makeData(), encoding: .utf8) ?? ""
        case .bytes:
            guard let bytes = parseBytes(reader) else {
                return nil
            }
            return bytes.makeData().base64EncodedString()
        case .flags:
            return reader.readInt32().map { Int($0) }
        case .bool:
            guard let id = reader.readInt32() else {
                return nil
            }
            if id == boolTrueId {
                return true
            }
            if id == boolFalseId {
                return false
            }
            return nil
        case .trueFlag:
            return true
        case let .vector(element):
            guard reader.readInt32() == vectorId, let count = reader.readInt32(), count >= 0, count < 1_000_000 else {
                return nil
            }
            var items: [Any] = []
            for _ in 0 ..< Int(count) {
                guard let item = read(element, schema: schema, reader: reader) else {
                    return nil
                }
                items.append(item)
            }
            return items
        case .object, .generic:
            guard let id = reader.readInt32() else {
                return nil
            }
            if id == boolTrueId {
                return true
            }
            if id == boolFalseId {
                return false
            }
            if id == vectorId {
                return nil
            }
            guard let constructor = schema.byId[id] else {
                return nil
            }
            return readConstructor(constructor, schema: schema, reader: reader)
        }
    }

    private static func readConstructor(_ constructor: Constructor, schema: Schema, reader: BufferReader) -> [String: Any]? {
        var flags: [String: Int32] = [:]
        var result: [String: Any] = ["_": constructor.name]
        for field in constructor.fields {
            if field.kind.isFlags {
                guard let word = reader.readInt32() else {
                    return nil
                }
                flags[field.name] = word
                continue
            }
            if let bit = field.flagBit, let flagField = field.flagField, (flags[flagField] ?? 0) & Int32(truncatingIfNeeded: 1 << bit) == 0 {
                continue
            }
            if field.kind.isTrueFlag {
                result[field.name] = true
                continue
            }
            guard let value = read(field.kind, schema: schema, reader: reader) else {
                return nil
            }
            result[field.name] = value
        }
        return result
    }

    private static func readWide(_ count: Int, reader: BufferReader) -> String? {
        guard let buffer = reader.readBuffer(count) else {
            return nil
        }
        let data = buffer.makeData()
        return data.reversed().map { String(format: "%02x", $0) }.joined()
    }

    private static func jsonLong(_ value: Int64) -> Any {
        if value >= -9007199254740991 && value <= 9007199254740991 {
            return NSNumber(value: value)
        }
        return String(value)
    }

    // MARK: - JSON helpers

    static func dictionary(_ value: Any) -> [String: Any]? {
        if let dictionary = value as? [String: Any] {
            return dictionary
        }
        guard let dictionary = value as? NSDictionary else {
            return nil
        }
        var result: [String: Any] = [:]
        for (key, item) in dictionary {
            if let key = key as? String {
                result[key] = item
            }
        }
        return result
    }

    static func array(_ value: Any) -> [Any]? {
        if let array = value as? [Any] {
            return array
        }
        if let array = value as? NSArray {
            return array.map { $0 }
        }
        return nil
    }

    static func integer(_ value: Any) -> Int64? {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return nil
            }
            return number.int64Value
        }
        if let text = value as? String {
            return Int64(text)
        }
        return nil
    }

    static func isTruthy(_ value: Any) -> Bool {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue
        }
        if let bool = value as? Bool {
            return bool
        }
        if let number = value as? NSNumber {
            return number.intValue != 0
        }
        return false
    }

    private static func isPresent(_ value: Any?, kind: Kind) -> Bool {
        guard let value, !(value is NSNull) else {
            return false
        }
        if kind.isTrueFlag {
            return isTruthy(value)
        }
        return true
    }

    private static func writeData(_ data: Data, buffer: Buffer) {
        if data.isEmpty {
            serializeBytes(Buffer(), buffer: buffer, boxed: false)
            return
        }
        var data = data
        data.withUnsafeMutableBytes { raw in
            let view = Buffer(memory: raw.baseAddress, size: raw.count, capacity: raw.count, freeWhenDone: false)
            serializeBytes(view, buffer: buffer, boxed: false)
        }
    }

    static func peerKey(_ kind: String, _ raw: Any) -> String {
        if let number = integer(raw) {
            return "\(kind)#\(number)"
        }
        if let text = raw as? String {
            return "\(kind)#\(text)"
        }
        return "\(kind)#?"
    }

    /// Replaces dialog ids and @usernames in peer-typed fields. Missing keys throw.
    static func applyingPeers(_ value: Any, resolved: [String: Any]) throws -> Any {
        guard let schema = schemaBox, let object = dictionary(value), let name = object["_"] as? String, let constructor = schema.byName[name] else {
            return value
        }
        return try mapObject(object, constructor: constructor, schema: schema, resolved: resolved)
    }

    private static func mapObject(_ object: [String: Any], constructor: Constructor, schema: Schema, resolved: [String: Any]) throws -> [String: Any] {
        var result = object
        for field in constructor.fields {
            guard let current = result[field.name], !(current is NSNull) else {
                continue
            }
            result[field.name] = try mapValue(current, kind: field.kind, schema: schema, resolved: resolved)
        }
        return result
    }

    private static func mapValue(_ value: Any, kind: Kind, schema: Schema, resolved: [String: Any]) throws -> Any {
        switch kind {
        case let .object(typeName):
            if peerKind(typeName) != nil, dictionary(value) == nil {
                if let text = value as? String, schema.byName[text] != nil {
                    return value
                }
                let key = peerKey(typeName, value)
                guard let replacement = resolved[key] else {
                    throw Failure(text: "PEER_NOT_FOUND")
                }
                return replacement
            }
            if let object = dictionary(value), let name = object["_"] as? String, let nested = schema.byName[name] {
                return try mapObject(object, constructor: nested, schema: schema, resolved: resolved)
            }
            return value
        case let .vector(element):
            guard let items = array(value) else {
                return value
            }
            return try items.map { try mapValue($0, kind: element, schema: schema, resolved: resolved) }
        case .generic:
            if let object = dictionary(value) {
                return try mapValue(object, kind: .object("X"), schema: schema, resolved: resolved)
            }
            return value
        default:
            return value
        }
    }

    /// Walks a request and lists dialog ids and @usernames standing in for peer objects.
    static func peerSlots(_ value: Any) -> [(kind: String, raw: Any)] {
        guard let schema = schemaBox, let object = dictionary(value), let name = object["_"] as? String, let constructor = schema.byName[name] else {
            return []
        }
        var slots: [(String, Any)] = []
        collect(object, constructor: constructor, schema: schema, slots: &slots)
        return slots
    }

    private static func collect(_ object: [String: Any], constructor: Constructor, schema: Schema, slots: inout [(String, Any)]) {
        for field in constructor.fields {
            guard let value = object[field.name], !(value is NSNull) else {
                continue
            }
            collectValue(value, kind: field.kind, schema: schema, slots: &slots)
        }
    }

    private static func collectValue(_ value: Any, kind: Kind, schema: Schema, slots: inout [(String, Any)]) {
        switch kind {
        case let .object(typeName):
            if peerKind(typeName) != nil, dictionary(value) == nil {
                if let text = value as? String, schema.byName[text] != nil {
                    return
                }
                slots.append((typeName, value))
                return
            }
            if let object = dictionary(value), let name = object["_"] as? String, let constructor = schema.byName[name] {
                collect(object, constructor: constructor, schema: schema, slots: &slots)
            }
        case let .vector(element):
            for item in array(value) ?? [] {
                collectValue(item, kind: element, schema: schema, slots: &slots)
            }
        case .generic:
            if let object = dictionary(value) {
                collectValue(object, kind: .object("X"), schema: schema, slots: &slots)
            }
        default:
            break
        }
    }

    static func peerKind(_ typeName: String) -> String? {
        switch typeName {
        case "InputPeer", "InputUser", "InputChannel", "InputDialogPeer", "InputNotifyPeer":
            return typeName
        default:
            return nil
        }
    }
}

private extension AlkuGramTL.Kind {
    var isFlags: Bool {
        if case .flags = self {
            return true
        }
        return false
    }

    var isTrueFlag: Bool {
        if case .trueFlag = self {
            return true
        }
        return false
    }

    var isLong: Bool {
        if case .long = self {
            return true
        }
        return false
    }
}
