import Foundation

/// Browser destinations only; opening a link never supplies credentials.
public struct AIUsageProviderLink: Identifiable, Sendable {
    public let title: String
    public let url: URL
    public var id: String { url.absoluteString }

    public static func links(for providerID: String) -> [Self] {
        let destinations: [(String, String)]
        switch providerID {
        case "claude": destinations = [(L("Status"), "https://status.anthropic.com/"), (L("Dashboard"), "https://claude.ai/settings/usage")]
        case "codex": destinations = [(L("Status"), "https://status.openai.com/"), (L("Dashboard"), "https://chatgpt.com/settings/usage")]
        case "copilot": destinations = [(L("Status"), "https://www.githubstatus.com/"), (L("Dashboard"), "https://github.com/settings/billing")]
        case "cursor": destinations = [(L("Status"), "https://status.cursor.com/"), (L("Dashboard"), "https://www.cursor.com/dashboard")]
        case "devin": destinations = [(L("Dashboard"), "https://app.devin.ai/settings/plans")]
        case "grok": destinations = [(L("Usage"), "https://grok.com/?_s=usage")]
        case "ollama": destinations = [(L("Usage"), "https://ollama.com/settings"), (L("API Keys"), "https://ollama.com/settings/keys")]
        case "opencode": destinations = [(L("Dashboard"), "https://opencode.ai/auth")]
        case "openrouter": destinations = [(L("Activity"), "https://openrouter.ai/activity"), (L("Credits"), "https://openrouter.ai/settings/credits")]
        case "zai": destinations = [(L("Dashboard"), "https://z.ai/manage-apikey/coding-plan/personal/my-plan"), (L("API Keys"), "https://z.ai/manage-apikey/apikey-list")]
        default: destinations = []
        }
        return destinations.compactMap { title, address in
            guard let url = URL(string: address), url.scheme == "https" else { return nil }
            return Self(title: title, url: url)
        }
    }
}
