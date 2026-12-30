import Foundation

/// The models endpoint lists IDs, including non-writing models. It does not
/// advertise reasoning capabilities. Keep provider defaults until the user
/// explicitly chooses an effort for this tab.
/// https://developers.openai.com/api/docs/guides/reasoning
enum WritingModelOptions {
    static func efforts(_ model: String) -> [String] {
        let id = model.replacingOccurrences(of: #"-\d{4}-\d{2}-\d{2}$"#, with: "", options: .regularExpression)
        let basic = ["low", "medium", "high"]
        let extended = basic + ["xhigh"]
        switch id {
        case "gpt-6.3-astra", "gpt-6.2-sol", "gpt-6.2-astra": return extended + ["max"]
        case "gpt-6.1-sol", "gpt-6-astra": return extended
        case "gpt-6.1-terra", "gpt-6-luna": return ["none"] + extended + ["max"]
        case "gpt-5.5", "gpt-5.4", "gpt-5.4-mini", "gpt-5.4-nano", "gpt-5.2": return ["none"] + extended
        case "gpt-5.1": return ["none"] + basic
        case "gpt-5", "gpt-5-mini", "gpt-5-nano": return ["minimal"] + basic
        case "o3", "o3-mini", "o4-mini", "o1": return basic
        default: return []
        }
    }

    /// Gateways may alias a model or accept only a subset of its native options.
    /// Offer explicit levels for unrecognized IDs without inferring a default.
    static func customEfforts(_ model: String, format: String, host: String?) -> [String] {
        guard ["chat", "responses", "messages"].contains(format) else { return [] }
        let id = model.lowercased().components(separatedBy: "/").last ?? ""
        if host?.lowercased() == "api.deepseek.com" || id.hasPrefix("deepseek-") {
            return (format == "responses" ? ["none"] : []) + ["low", "high", "max"]
        }
        if format != "messages" {
            let known = efforts(id)
            if !known.isEmpty { return known }
        }
        let basic = ["low", "medium", "high"]
        if id.hasPrefix("claude-opus-4-5") { return basic }
        if id.hasPrefix("claude-opus-4-6") || id.hasPrefix("claude-sonnet-4-6") ||
            id.hasPrefix("claude-mythos-preview") { return basic + ["max"] }
        return basic + ["xhigh", "max"]
    }

    static func menuOrder(_ names: [String], current: String) -> [String] {
        let prefix = current.lowercased()
        func rank(_ name: String) -> Int {
            if name == current { return 0 }
            if !prefix.isEmpty && name.lowercased().hasPrefix(prefix) { return 1 }
            if !efforts(name).isEmpty { return 2 }
            return name.hasPrefix("gpt-") || name.hasPrefix("o") ? 3 : 4
        }
        return names.sorted { rank($0) < rank($1) }
    }
}
