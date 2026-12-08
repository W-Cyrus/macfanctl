import Foundation
import FanControlClient
import MCP

func schema(_ json: String) throws -> Value {
    try JSONDecoder().decode(Value.self, from: Data(json.utf8))
}

let noInput = try schema(#"{"type":"object","additionalProperties":false}"#)
let profileInput = try schema(#"{"type":"object","properties":{"name":{"type":"string"}},"required":["name"],"additionalProperties":false}"#)
let overrideInput = try schema("""
{
  "type":"object",
  "additionalProperties":false,
  "required":["mode"],
  "properties":{
    "mode":{"type":"string","enum":["fixed","profile","auto"]},
    "rpm":{"type":"number","minimum":0,"maximum":20000,"description":"Required in fixed mode"},
    "profile":{"type":"string","description":"Existing profile ID, required in profile mode"},
    "duration_seconds":{"type":["number","null"],"minimum":10,"maximum":86400,"description":"Omit for an indefinite override"},
    "label":{"type":"string","minLength":1,"maxLength":24}
  }
}
""")
let policyInput = try schema("""
{
  "type":"object",
  "additionalProperties":false,
  "required":["revision","policy"],
  "properties":{
    "revision":{"type":"string","description":"Revision from get_policy"},
    "policy":{
      "type":"object",
      "required":["profiles","active_profile","strategy","schedule"],
      "properties":{
        "profiles":{"type":"object","additionalProperties":{
          "type":"object","required":["steps"],
          "properties":{"label":{"type":"string"},"auto_below_c":{"type":"number"},
            "control":{"type":"object","description":"Per-profile overrides. Empty object restores inheritance.",
              "properties":{"strategy":{"enum":["step","linear"]},"hysteresis_rpm":{"type":"number"},
                "step_hysteresis_c":{"type":"number"},"downshift_hold_seconds":{"type":"number"},
                "auto_hysteresis_c":{"type":"number"},"downshift_rpm_per_second":{"type":"number"},
                "linear_smoothing_seconds":{"type":"number"}}},
            "steps":{"type":"array","items":{"type":"object","required":["temp","rpm"],
              "properties":{"temp":{"type":"number"},"rpm":{"type":"number"}}}}}
        }},
        "active_profile":{"type":"string","description":"Configured default profile ID"},
        "strategy":{"type":"string","enum":["step","linear"]},
        "schedule":{"type":"array","description":"Ordered local-time HH:mm rules. First match wins.",
          "items":{"type":"object","required":["start","end"],
            "properties":{"start":{"type":"string"},"end":{"type":"string"},
              "mode":{"type":"string"},"profile":{"type":"string"},"rpm":{"type":"number"},
              "curve":{"type":"array","items":{"type":"object","required":["temp","rpm"],
                "properties":{"temp":{"type":"number"},"rpm":{"type":"number"}}}}}}}
      }
    }
  }
}
""")

let specifications: [(name: String, command: String, description: String, input: Value, readOnly: Bool)] = [
    ("get_status", "status", "Read temperatures, fan RPM, real-time system and chip power when available, thermal state, and active control or temporary override.", noInput, true),
    ("get_policy", "policy-get", "Read the revision, profiles, and ordered schedule.", noInput, true),
    ("validate_policy", "policy-validate", "Check a proposed policy document without saving it.", policyInput, true),
    ("save_policy", "policy-save", "Persist and hot-reload a complete policy document, including the schedule. Start from get_policy to preserve existing rules.", policyInput, false),
    ("set_profile", "set-profile", "Enable an existing profile as a manual override.", profileInput, false),
    ("set_temporary_override", "set-override", "Temporarily use a fixed RPM, an existing profile, or system auto. The prior control mode resumes on expiry or cancellation.", overrideInput, false),
    ("clear_override", "clear-override", "Cancel the temporary override and resume the prior control mode.", noInput, false),
    ("follow_schedule", "follow-schedule", "Clear manual overrides and follow the saved schedule.", noInput, false),
    ("restore_auto", "restore-auto", "Request that the daemon hand control back to macOS.", noInput, false),
    ("resume", "resume", "Resume daemon-managed fan control.", noInput, false)
]

let server = Server(name: "MacFanCtl", version: "0.8.0", capabilities: .init(tools: .init(listChanged: false)))
await server.withMethodHandler(ListTools.self) { _ in
    ListTools.Result(tools: specifications.map {
        Tool(name: $0.name, description: $0.description, inputSchema: $0.input,
             annotations: .init(readOnlyHint: $0.readOnly, openWorldHint: false))
    })
}
await server.withMethodHandler(CallTool.self) { parameters in
    guard let tool = specifications.first(where: { $0.name == parameters.name }) else {
        return .init(content: [.text(text: "Unknown MacFanCtl tool", annotations: nil, _meta: nil)], isError: true)
    }
    var request: [String: Any] = ["cmd": tool.command]
    let required: [String]
    let optional: [String]
    switch tool.command {
    case "policy-validate", "policy-save":
        required = ["revision", "policy"]
        optional = []
    case "set-profile":
        required = ["name"]
        optional = []
    case "set-override":
        required = ["mode"]
        optional = ["rpm", "profile", "duration_seconds", "label"]
    default:
        required = []
        optional = []
    }
    for key in required {
        guard parameters.arguments?[key] != nil else {
            return .init(content: [.text(text: "Missing required argument: \(key)", annotations: nil, _meta: nil)], isError: true)
        }
    }
    for key in required + optional {
        guard let value = parameters.arguments?[key] else { continue }
        request[key] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
    }

    let response: [String: Any]
    do {
        response = try DaemonClient().request(request)
    } catch let failure as ControlFailure {
        response = failure.response
    } catch {
        return .init(content: [.text(text: error.localizedDescription, annotations: nil, _meta: nil)], isError: true)
    }
    let data = try JSONSerialization.data(withJSONObject: response, options: .sortedKeys)
    let structured: Value? = try JSONDecoder().decode(Value.self, from: data)
    return CallTool.Result(content: [.text(text: String(decoding: data, as: UTF8.self), annotations: nil, _meta: nil)],
                 structuredContent: structured,
                 isError: response["ok"] as? Bool != true)
}
try await server.start(transport: StdioTransport())
await server.waitUntilCompleted()
