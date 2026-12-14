//! Symaira Vault session switch for the HUD. Cockpit only drives the installed
//! `symvault` CLI (`unlock --check`, `unlock`, `lock`); the vault itself, its
//! Touch ID prompt and its fixed session maximum stay Vault's business.
//!
//! Every command is `human_only` and none has an MCP name: an agent that could
//! call `vault unlock` could raise a Touch ID sheet the user did not ask for.

use serde_json::json;

use crate::{CommandSpec, Risk};

pub fn specs() -> Vec<CommandSpec> {
    let spec = |name, cli_path| CommandSpec {
        name,
        cli_path,
        mcp_name: None,
        area: "vault",
        risk: Risk::HumanOnly,
        input_schema: json!({"type": "object", "properties": {}, "required": []}),
    };
    vec![
        spec("vault.status", "vault status"),
        spec("vault.unlock", "vault unlock"),
        spec("vault.lock", "vault lock"),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::commands;

    #[test]
    fn status_unlock_lock_and_none_for_agents() {
        let paths: Vec<_> = specs().iter().map(|s| s.cli_path).collect();
        assert_eq!(paths, ["vault status", "vault unlock", "vault lock"]);
        for s in specs() {
            assert_eq!(s.risk, Risk::HumanOnly, "{}", s.name);
            assert!(s.mcp_name.is_none(), "{} must not be an MCP tool", s.name);
            assert!(
                commands().iter().any(|c| c.name == s.name),
                "{} is missing from the register",
                s.name
            );
        }
    }

    #[test]
    fn no_tool_in_the_register_mentions_the_vault() {
        for tool in commands().iter().filter_map(|c| c.mcp_name) {
            for word in ["vault", "unlock"] {
                assert!(!tool.contains(word), "{tool} looks like a vault tool");
            }
        }
    }
}
