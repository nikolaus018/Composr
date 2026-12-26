import Foundation

/// Any JSON value, with readers that explain what was wrong.
public enum JSON: Codable, Equatable, Sendable, ExpressibleByStringLiteral, ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral
{
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])
    public init(stringLiteral v: String) { self = .string(v) }
    public init(booleanLiteral v: Bool) { self = .bool(v) }
    public init(floatLiteral v: Double) { self = .number(v) }
    public init(integerLiteral v: Int) { self = .number(Double(v)) }
    public init(arrayLiteral v: JSON...) { self = .array(v) }
    public init(dictionaryLiteral v: (String, JSON)...) { self = .object(Dictionary(v) { $1 }) }

    public init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? c.decode(Double.self) {
            self = .number(v)
        } else if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if let v = try? c.decode([JSON].self) {
            self = .array(v)
        } else {
            self = .object(try c.decode([String: JSON].self))
        }
    }
    public func encode(to e: Encoder) throws {
        var c = e.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): if v == v.rounded(), abs(v) < 1e15 { try c.encode(Int64(v)) } else { try c.encode(v) }
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
    public static func parse(_ d: Data) -> JSON? { try? JSONDecoder().decode(JSON.self, from: d) }
    public static func parse(_ s: String) -> JSON? { parse(Data(s.utf8)) }
    /// One line, so it can be sent as one message.
    public var data: Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(self)) ?? Data("null".utf8)
    }

    public subscript(_ k: String) -> JSON {
        if case .object(let o) = self { return o[k] ?? .null }
        return .null
    }
    public var isNull: Bool { self == .null }
    public var text: String? {
        switch self {
        case .string(let s): s
        case .number(let n): n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        default: nil
        }
    }
    /// Nothing in a song is counted in billions. Such a number, or one that isn't finite, is a mistake, and turning it into a whole one would crash.
    public var number: Double? {
        let v: Double? =
            switch self {
            case .number(let n): n
            case .string(let s): Double(s.trimmingCharacters(in: .whitespaces))
            default: nil
            }
        return v.flatMap { abs($0) < 1e9 ? $0 : nil }
    }
    public var bool: Bool? {
        switch self {
        case .bool(let b): b
        case .number(let n): n != 0
        case .string(let s): ["true": true, "yes": true, "on": true, "false": false, "no": false, "off": false][s.lowercased()]
        default: nil
        }
    }
    /// A list, also when just one thing was given, or when the list arrived as text.
    public var list: [JSON]? {
        switch self {
        case .array(let a): return a
        case .null: return nil
        case .string(let s):
            if s.hasPrefix("["), let j = JSON.parse(s), case .array(let a) = j { return a }
            return [self]
        default: return [self]
        }
    }
    public var object: [String: JSON]? {
        if case .object(let o) = self { return o }
        if case .string(let s) = self, s.hasPrefix("{"), let j = JSON.parse(s) { return j.object }
        return nil
    }
}

/// Something the assistant got wrong, said so it can fix it by itself.
/// `at` is which request of a list went wrong, so the others don't have to be sent again.
public struct AssistError: LocalizedError, Equatable {
    public var message: String, at: Int?
    /// More places in the same request with something wrong, so all of them can be put right at once.
    public var more: [Int] = []
    public init(_ m: String, at: Int? = nil, more: [Int] = []) {
        message = m
        self.at = at
        self.more = more
    }
    public var errorDescription: String? { message }
}
