import Foundation

struct ComputerUseSelector {
    let role: String?
    let name: String?
    init(_ value: ScriptValue) throws {
        guard let fields = value.fields, !fields.isEmpty, fields.keys.allSatisfy({ ["role", "name"].contains($0) }),
              fields.values.allSatisfy({ $0.string.map { !$0.isEmpty && $0.utf8.count <= 256 } == true }) else {
            throw ComputerUseRefusal("A selector needs role and/or name, each a nonempty string up to 256 bytes.")
        }
        role = fields["role"]?.string; name = fields["name"]?.string
    }
    func matches(_ row: ScriptValue) -> Bool {
        (role == nil || row["role"].string == role) && (name == nil || row["name"].string == name)
    }
}

enum ComputerUseTarget {
    case focus, row(Int), token(String), point(Double, Double), selector(ComputerUseSelector)
    init(_ value: ScriptValue, allowFocus: Bool = false) throws {
        switch value {
        case .null where allowFocus: self = .focus
        case .number(let n) where n >= 0 && n <= Double(Int32.max) && n.rounded() == n: self = .row(Int(n))
        case .string(let s) where !s.isEmpty && s.utf8.count <= 256: self = .token(s)
        case .array(let point) where point.count == 2:
            guard let x = point[0].number, let y = point[1].number, x.isFinite, y.isFinite, x >= 0, y >= 0 else {
                throw ComputerUseRefusal("Coordinates must be finite nonnegative pixels.")
            }
            self = .point(x, y)
        case .object: self = .selector(try .init(value))
        default: throw ComputerUseRefusal("Use a selector, current row/token, or [x, y].")
        }
    }
}

/// Validated action intent, independent of transport and permission ownership.
struct ComputerUseInput {
    // Temporary demo policy, explicitly authorized on 2026-11-20. Slice 8
    // replaces this default with permission-backed foreground admission.
    static func deliveryMode(for tool: String) -> String {
        ["set_value", "select_text"].contains(tool) ? "background" : "foreground"
    }

    let target: ComputerUseTarget
    var tool: String
    var arguments: [String: NativeDriverValue] = [:]
    init(_ method: ScriptOperation, _ args: [ScriptValue]) throws {
        func arity(_ count: ClosedRange<Int>) throws {
            guard count.contains(args.count) else { throw ComputerUseRefusal("Wrong argument count for \(method.rawValue).") }
        }
        func string(_ i: Int) throws -> String {
            guard let s = args[i].string else { throw ComputerUseRefusal("Expected a string.") }; return s
        }
        switch method {
        case .click, .doubleClick, .rightClick:
            try arity(method == .click ? 1...2 : 1...1)
            target = try .init(args[0]); tool = method == .click ? "click" : (method == .doubleClick ? "double_click" : "right_click")
            if args.count == 2 {
                guard let opts = args[1].fields, opts.keys.allSatisfy({ ["action", "button", "count"].contains($0) }) else {
                    throw ComputerUseRefusal("click options are action, button and count.")
                }
                if let action = opts["action"] {
                    guard let s = action.string, ["press", "show_menu", "pick", "confirm", "cancel", "open", "show_alternate_ui", "show_default_ui"].contains(s) else {
                        throw ComputerUseRefusal("Unsupported accessibility action.")
                    }
                    arguments["action"] = .string(s)
                }
                if let button = opts["button"] {
                    guard let s = button.string, ["left", "right"].contains(s) else { throw ComputerUseRefusal("Unsupported click button.") }
                    arguments["button"] = .string(s)
                }
                if let count = opts["count"] {
                    guard let n = count.number, n == 1 || n == 2 else { throw ComputerUseRefusal("Click count must be 1 or 2.") }
                    arguments["count"] = .integer(Int(n))
                }
            }
            if case .point = target {
                guard arguments["action"] == nil else { throw ComputerUseRefusal("AX actions require an element target.") }
                tool = "click"
                if method == .doubleClick { arguments["count"] = .integer(2) }
                if method == .rightClick { arguments["button"] = .string("right") }
            } else if arguments["count"] != nil { throw ComputerUseRefusal("Use doubleClick for an element; count is for pixels.") }
        case .typeText, .pressKey:
            try arity(1...2); target = try .init(args.count == 2 ? args[1] : .null, allowFocus: args.count == 1)
            if method == .typeText { tool = "type_text"; arguments["text"] = .string(try string(0)) }
            else {
                let keys: [String]
                if let chord = args[0].array {
                    guard chord.allSatisfy({ $0.string != nil }) else { throw ComputerUseRefusal("Key chord must contain strings.") }
                    keys = chord.compactMap(\.string)
                } else { keys = try string(0).split(separator: "+", omittingEmptySubsequences: false).map(String.init) }
                guard !keys.isEmpty, keys.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 32 }), keys.count <= 6 else { throw ComputerUseRefusal("Invalid key chord.") }
                if keys.count > 1 {
                    guard keys.dropLast().allSatisfy({ ["cmd", "shift", "option", "alt", "ctrl", "fn"].contains($0) }) else { throw ComputerUseRefusal("Invalid chord modifier.") }
                    tool = "hotkey"; arguments["keys"] = .array(keys.map(NativeDriverValue.string))
                } else { tool = "press_key"; arguments["key"] = .string(keys[0]) }
            }
        case .scroll:
            try arity(2...3); target = try .init(args[0]); tool = "scroll"
            let direction = try string(1)
            guard ["up", "down", "left", "right"].contains(direction) else { throw ComputerUseRefusal("Invalid scroll direction.") }
            let amount = args.count == 3 ? args[2].number : 3
            guard let amount, amount.rounded() == amount, (1...50).contains(amount) else { throw ComputerUseRefusal("Scroll amount must be 1–50 line units.") }
            arguments = ["direction": .string(direction), "amount": .integer(Int(amount)), "by": .string("line")]
        case .setValue, .selectText:
            try arity(2...2); target = try .init(args[0]); tool = method == .setValue ? "set_value" : "select_text"
            arguments[method == .setValue ? "value" : "text"] = .string(try string(1))
        case .drag:
            throw ComputerUseRefusal("Drag is unavailable with this driver pin because it cannot bind input to the source capture.", code: "unsupportedTarget")
        default: throw ComputerUseRefusal("Not an input operation.")
        }
        if case .point = target, ![.click, .doubleClick, .rightClick].contains(method) {
            throw ComputerUseRefusal("This operation does not support capture-bound pixel targets. Use an AX target.", code: "unsupportedTarget")
        }
    }
}
