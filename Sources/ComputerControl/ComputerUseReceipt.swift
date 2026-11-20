import Foundation

enum ComputerUseReceipt {
    static func action(_ result: NativeDriverValue, tool: String) -> ComputerUseActionResult {
        let data = result.toolData
        // The fork's selection tool predates the shared action envelope. Its
        // explicit range read-back is the proof; ordinary "ok" is never enough.
        if tool == "select_text", result["isError"] != .bool(true), data["effect"] == .string("confirmed"),
           data["verified"] == .bool(true), data["path"] == .string("ax"),
           let location = data["range"]["location"].int, location >= 0,
           let length = data["range"]["length"].int, length >= 0 {
            return .init(effect: .confirmed, dispatch: .completed, route: "accessibility", deliveryMode: "background")
        }
        let effect = data["effect"].string.flatMap(ComputerUseEffect.init(rawValue:))
        let route = data["route"].string, delivery = data["delivery"]["mode"].string
        let code = data["code"].string ?? data["error"]["code"].string ?? data["refusal"]["code"].string
        let hint = data["hint"].string ?? data["error"]["hint"].string ?? data["refusal"]["message"].string
        guard let effect, effect != .unknown, data["execution_state"] != .string("unknown"),
              (effect == .refused && data["delivery"]["delivered_count"].int ?? 0 == 0 &&
               data["delivered_chars"].int ?? 0 == 0 && data["dispatched"] != .bool(true)) ||
              (effect != .refused && (result["isError"] != .bool(true) || effect == .partial) && route != nil &&
               delivery == ComputerUseInput.deliveryMode(for: tool)) else {
            return .init(effect: .unknown, dispatch: .unknown, route: route, deliveryMode: delivery, code: code,
                         hint: hint ?? "Driver returned no usable input receipt. Do not retry; observe the effect.")
        }
        return .init(effect: effect, dispatch: effect == .refused ? .notDispatched : .completed,
                     route: route, deliveryMode: delivery, code: code,
                     hint: hint ?? (effect == .refused ? "Driver refused the operation. Observe before further input." : nil),
                     deliveredCount: data["delivery"]["delivered_count"].int ?? data["delivered_chars"].int)
    }
}
