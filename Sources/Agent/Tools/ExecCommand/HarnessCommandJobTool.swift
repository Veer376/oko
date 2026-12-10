import Foundation

struct HarnessCommandJobTool {
    static let name = "command_job"
    static let definition: JSONValue = .object([
        "type": .string("function"), "name": .string(name), "strict": .bool(false),
        "description": .string("Reads a background job's status and latest output in this chat, or stops it and returns its final status."),
        "parameters": .object(["type": .string("object"), "required": .array([.string("job")]),
            "additionalProperties": .bool(false), "properties": .object([
                "job": .object(["type": .string("integer"), "description": .string("Job number returned by exec_command.")]),
                "stop": .object(["type": .string("boolean"), "description": .string("Stop the job. Default false.")]),
                "max_output_tokens": .object(["type": .string("integer"), "description": .string("Latest output to return. Default 2000.")])
            ])])
    ])

    let id: Int
    let stop: Bool
    let outputTokens: Int

    init(_ call: HarnessFunctionCall) throws {
        let fields = try HarnessCommandTool.fields(call, allowing: ["job", "stop", "max_output_tokens"])
        id = try HarnessCommandTool.number(fields, "job")
        guard id > 0 else { throw HarnessCommandTool.Invalid(message: "job must be a positive integer.") }
        stop = try HarnessCommandTool.flag(fields, "stop")
        outputTokens = min(try HarnessCommandTool.number(fields, "max_output_tokens", fallback: 2000), HarnessCommandTool.captureBytes / 4)
    }
}
