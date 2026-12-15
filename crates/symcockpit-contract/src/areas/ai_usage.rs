//! Rate-limit reset claims for AI usage (#454). Spending a reset grant is
//! risky: the command only records a plan from Brain's dry run, and an agent
//! gets `plan_claim_reset`; the grant is spent only when the human confirms
//! the plan.

use serde_json::json;

use crate::{CommandSpec, Risk};

pub fn specs() -> Vec<CommandSpec> {
    vec![CommandSpec {
        name: "ai-usage.claim-reset",
        cli_path: "ai-usage claim-reset",
        mcp_name: Some("plan_claim_reset"),
        area: "ai-usage",
        risk: Risk::Risky,
        input_schema: json!({
            "type": "object",
            "properties": {
                "provider": {
                    "type": "string",
                    "enum": ["claude"],
                    "description": "Provider that issued the reset grant. Claude is the only provider Brain reports reset grants for."
                },
                "grant_id": {
                    "type": "string",
                    "description": "Reset grant id from the Claude reset grants block (snapshot.reset_grants.grants[].id). The plan is read with a dry run and spends nothing; confirm_plan spends exactly this grant."
                }
            },
            "required": ["provider", "grant_id"]
        }),
    }]
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::commands;

    #[test]
    fn claiming_a_reset_is_risky_and_reaches_agents_only_as_a_plan() {
        let specs = specs();
        assert_eq!(specs.len(), 1);
        let claim = &specs[0];
        assert_eq!(claim.name, "ai-usage.claim-reset");
        assert_eq!(claim.cli_path, "ai-usage claim-reset");
        assert_eq!(claim.risk, Risk::Risky);
        assert_eq!(claim.mcp_name, Some("plan_claim_reset"));
        assert!(commands().iter().any(|c| c.name == claim.name));
        for required in ["provider", "grant_id"] {
            let schema = &claim.input_schema;
            assert!(
                schema["properties"].get(required).is_some(),
                "schema lacks {required}"
            );
            assert!(
                schema["required"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .any(|r| r == required),
                "schema does not require {required}"
            );
        }
    }
}
