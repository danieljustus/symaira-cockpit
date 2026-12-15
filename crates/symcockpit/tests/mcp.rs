//! The MCP server in-process: wire behaviour of v0.12 (observed on the Swift
//! binary), tool visibility, native read and write tools, and what a tool without a
//! handler answers (unsupported) — all against fakes.

mod common;

use std::path::Path;

use common::{app, v012_part};
use serde_json::{Value, json};
use symcockpit::app::{App, Context, Output};
use symcockpit::mcp::{Server, tools, tools_list};
use symcockpit_store::Config;

struct Fixture {
    tmp: tempfile::TempDir,
    app: App,
}

fn fixture() -> Fixture {
    let tmp = tempfile::tempdir().unwrap();
    let app = app(tmp.path());
    // The display, keep-awake and profile writes run in-process: fakes only.
    symcockpit::writes::install(
        symcockpit_testkit::tune_write::rig(&app.paths.data_dir)
            .split()
            .0,
    );
    Fixture { tmp, app }
}

impl Fixture {
    /// Sends one request line with the given config mode and data dir override.
    fn ask_with(&self, mode: &str, data_dir: Option<&Path>, line: &str) -> Option<Value> {
        let config = Config {
            mcp_mode: mode.into(),
            ..Config::default()
        };
        let data = data_dir.map_or_else(|| self.app.paths.data_dir.clone(), Path::to_path_buf);
        let ctx = Context {
            config: &config,
            paths: &self.app.paths,
            data_dir: &data,
            data_dir_override: data_dir,
            env: &self.app.env,
            services: &self.app.services,
        };
        Server::new(&self.app, &ctx).handle_line(line)
    }

    fn ask(&self, line: &str) -> Value {
        self.ask_with("full", None, line).expect("a response")
    }

    fn call(&self, tool: &str, arguments: Value) -> Value {
        self.ask(&json!({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": tool, "arguments": arguments}}).to_string())
    }
}

fn error_of(response: &Value) -> (i64, &str) {
    (
        response["error"]["code"].as_i64().unwrap(),
        response["error"]["message"].as_str().unwrap(),
    )
}

fn text_of(response: &Value) -> &str {
    assert_eq!(response["result"]["isError"], false, "{response}");
    assert_eq!(response["result"]["content"][0]["type"], "text");
    response["result"]["content"][0]["text"].as_str().unwrap()
}

#[test]
fn handshake_and_protocol_errors_match_the_swift_server() {
    let f = fixture();
    // Transcript recorded from the v0.12 binary (`symcockpit serve`).
    let init = f.ask(r#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"x","version":"1"}}}"#);
    assert_eq!(
        init,
        json!({"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","serverInfo":{"name":"symcockpit","version":symcockpit::VERSION},"capabilities":{"tools":{"listChanged":false}}}})
    );
    assert_eq!(
        f.ask(r#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#),
        json!({"jsonrpc":"2.0","id":2,"result":{}})
    );
    assert_eq!(
        f.ask(r#"{"id":12,"method":"ping"}"#)["id"],
        12,
        "jsonrpc is optional"
    );
    assert_eq!(
        f.ask(r#"{"jsonrpc":"2.0","id":"abc","method":"ping"}"#)["id"],
        "abc"
    );
    for (line, id, code, message) in [
        ("not json", Value::Null, -32700, "Parse error"),
        ("[1]", Value::Null, -32600, "Invalid Request"),
        ("5", Value::Null, -32600, "Invalid Request"),
        (
            r#"{"jsonrpc":"2.0","id":1.5,"method":"ping"}"#,
            Value::Null,
            -32600,
            "Invalid Request",
        ),
        (
            r#"{"jsonrpc":"2.0","id":13,"method":5}"#,
            Value::Null,
            -32600,
            "Invalid Request",
        ),
        (
            r#"{"jsonrpc":2,"id":13,"method":"ping"}"#,
            Value::Null,
            -32600,
            "Invalid Request",
        ),
        (
            r#"{"jsonrpc":"1.0","id":4,"method":"ping"}"#,
            json!(4),
            -32600,
            "Invalid Request: jsonrpc must be \"2.0\"",
        ),
        (
            r#"{"jsonrpc":"2.0","id":3,"method":"nope"}"#,
            json!(3),
            -32601,
            "Method not found: nope",
        ),
        (
            r#"{"jsonrpc":"2.0","id":14,"method":"initialize","params":5}"#,
            json!(14),
            -32602,
            "Invalid params: Type mismatch: expected Dictionary<String, Any>",
        ),
        (
            r#"{"jsonrpc":"2.0","id":14,"method":"initialize","params":{"protocolVersion":1}}"#,
            json!(14),
            -32602,
            "Invalid params: Type mismatch: expected String",
        ),
        (
            r#"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{}}"#,
            json!(6),
            -32602,
            "Invalid params: Missing key: name",
        ),
        (
            r#"{"jsonrpc":"2.0","id":8,"method":"tools/call"}"#,
            json!(8),
            -32602,
            "Invalid params: Missing key: name",
        ),
        (
            r#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":5}}"#,
            json!(7),
            -32602,
            "Invalid params: Type mismatch: expected String",
        ),
        (
            r#"{"jsonrpc":"2.0","id":11,"method":"tools/call","params":{"name":"get_history","arguments":5}}"#,
            json!(11),
            -32602,
            "Invalid params: Type mismatch: expected Dictionary<String, Any>",
        ),
        (
            r#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"nonesuch"}}"#,
            json!(5),
            -32603,
            "Unknown tool 'nonesuch'.",
        ),
    ] {
        let response = f.ask(line);
        assert_eq!(response["id"], id, "{line}");
        assert_eq!(error_of(&response), (code, message), "{line}");
        assert_eq!(response["jsonrpc"], "2.0");
    }
    // `tools/list` takes any params; notifications are never answered, not even with an error.
    assert!(
        f.ask(r#"{"jsonrpc":"2.0","id":15,"method":"tools/list","params":5}"#)["result"]["tools"]
            .is_array()
    );
    for line in [
        r#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
        r#"{"jsonrpc":"2.0","id":null,"method":"ping"}"#,
        r#"{"jsonrpc":"2.0","method":"nope"}"#,
    ] {
        assert!(f.ask_with("full", None, line).is_none(), "{line}");
    }
}

#[test]
fn tools_list_equals_the_recorded_v012_result() {
    let f = fixture();
    let fixture_text = std::fs::read_to_string(
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../oracle/v0.12/cases/mcp-tools-list.json"),
    )
    .unwrap();
    let expected: Value = serde_json::from_str(&fixture_text).unwrap();
    let listed = f.ask(r#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)["result"].clone();
    assert_eq!(v012_part(&listed), expected);
    assert_eq!(v012_part(&tools_list(&tools(false))), expected);
    // 26 from v0.12, then the tools of the areas.
    assert_eq!(listed["tools"].as_array().unwrap().len(), 51);
}

/// The tools of the newer areas, as listed, against `snapshots/mcp/tools_list.json`.
/// `SYMCOCKPIT_UPDATE_SNAPSHOTS=1` rewrites the file; review the diff.
#[test]
fn the_new_tools_match_their_schema_snapshot() {
    let f = fixture();
    let listed = f.ask(r#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)["result"].clone();
    let v012 = v012_part(&listed);
    let newer: Vec<Value> = listed["tools"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|t| !v012["tools"].as_array().unwrap().contains(t))
        .cloned()
        .collect();
    let actual = json!({"tools": newer});
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../snapshots/mcp/tools_list.json");
    if std::env::var_os("SYMCOCKPIT_UPDATE_SNAPSHOTS").is_some() {
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(&path, serde_json::to_string_pretty(&actual).unwrap() + "\n").unwrap();
    }
    let expected: Value = serde_json::from_str(&std::fs::read_to_string(&path).unwrap()).unwrap();
    assert_eq!(
        actual, expected,
        "tool list changed: update the snapshot on purpose"
    );
    // Every tool of the register is listed, has a description, and is declared once.
    let register: Vec<&str> = symcockpit_contract::commands()
        .iter()
        .filter_map(|c| c.mcp_name)
        .collect();
    let mut names: Vec<&str> = listed["tools"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| t["name"].as_str().unwrap())
        .collect();
    names.sort_unstable();
    let mut sorted = register.clone();
    sorted.sort_unstable();
    assert_eq!(names, sorted, "register and tools/list disagree");
    for tool in listed["tools"].as_array().unwrap() {
        assert!(!tool["description"].as_str().unwrap().is_empty());
    }
}

#[test]
fn no_human_only_command_is_ever_listed_and_annotations_follow_the_risk() {
    let f = fixture();
    let listed = f.ask(r#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)["result"].clone();
    for tool in listed["tools"].as_array().unwrap() {
        let name = tool["name"].as_str().unwrap();
        let spec = symcockpit_contract::commands()
            .iter()
            .find(|c| c.mcp_name == Some(name))
            .unwrap();
        assert_ne!(spec.risk, symcockpit_contract::Risk::HumanOnly, "{name}");
        let hints = &tool["annotations"];
        if v012_part(&listed)["tools"]
            .as_array()
            .unwrap()
            .contains(tool)
        {
            assert!(hints.is_null(), "{name}: v0.12 lists no annotations");
        } else if name == "confirm_plan" {
            assert_eq!(hints["destructiveHint"], true);
        } else if spec.risk == symcockpit_contract::Risk::Read && !name.starts_with("plan_") {
            assert_eq!(hints["readOnlyHint"], true, "{name}");
        } else {
            assert_eq!(hints["readOnlyHint"], false, "{name}");
            assert_eq!(hints["destructiveHint"], false, "{name}");
        }
    }
}

#[test]
fn read_only_mode_lists_only_tools_that_only_look_and_hides_the_rest() {
    let f = fixture();
    let list = f
        .ask_with(
            "read-only",
            None,
            r#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
        )
        .unwrap();
    let names: Vec<&str> = list["result"]["tools"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| t["name"].as_str().unwrap())
        .collect();
    assert_eq!(
        &names[..12],
        [
            "get_capabilities",
            "get_sensors",
            "get_battery",
            "list_displays",
            "get_system_metrics",
            "get_top_processes",
            "get_ai_usage",
            "keep_awake_status",
            "get_brightness",
            "list_profiles",
            "get_status",
            "get_history"
        ]
    );
    // After the 12 of v0.12 only read tools of the areas follow: no plan_*
    // tool (it writes a plan record) and no confirm_plan.
    assert_eq!(names.len(), 23);
    assert!(
        names[12..]
            .iter()
            .all(|n| !n.starts_with("plan_") && *n != "confirm_plan")
    );
    for mode in ["read_only", "READONLY"] {
        let l = f
            .ask_with(
                mode,
                None,
                r#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
            )
            .unwrap();
        assert_eq!(l["result"]["tools"].as_array().unwrap().len(), 23, "{mode}");
    }
    // A hidden write tool is as unknown as a typo.
    let f = fixture();
    let hidden = f.ask_with("read-only", None, r#"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"set_fan","arguments":{"fraction":1}}}"#).unwrap();
    assert_eq!(error_of(&hidden), (-32603, "Unknown tool 'set_fan'."));
}

#[test]
fn native_read_tools_return_compact_sorted_json_text() {
    let mut f = fixture();
    f.app.handlers.register("sensors", |_, _| {
        Ok(Output::Json(
            json!({"z": 2.0, "a": "/x", "thermal_pressure": "nominal"}),
        ))
    });
    let response = f.call("get_sensors", json!({}));
    assert_eq!(
        text_of(&response),
        r#"{"a":"\/x","thermal_pressure":"nominal","z":2}"#
    );
    // Extra arguments are ignored, like Swift's argument-less tools.
    assert_eq!(
        text_of(&f.call("get_sensors", json!({"whatever": true}))),
        text_of(&response)
    );
    f.app.handlers.register("awake.status", |_, _| {
        Ok(Output::Json(json!({"active": false})))
    });
    assert_eq!(
        text_of(&f.call("keep_awake_status", json!({}))),
        r#"{"active":false}"#
    );
}

#[test]
fn top_processes_validates_and_passes_arguments_to_the_handler() {
    let mut f = fixture();
    f.app.handlers.register("processes", |_, req| {
        let symcockpit::app::Params::Processes(p) = &req.params else { panic!() };
        Ok(Output::Json(json!({"sort": p.sort.as_str(), "limit": p.limit, "interval": p.interval, "json": req.json})))
    });
    assert_eq!(
        text_of(&f.call("get_top_processes", json!({}))),
        r#"{"interval":1,"json":true,"limit":6,"sort":"cpu"}"#
    );
    assert_eq!(
        text_of(&f.call(
            "get_top_processes",
            json!({"sort_by": "Memory", "limit": 20})
        )),
        r#"{"interval":1,"json":true,"limit":20,"sort":"memory"}"#
    );
    // A non-integral or non-numeric limit falls back to the default, like `intValue`.
    assert!(text_of(&f.call("get_top_processes", json!({"limit": 2.5}))).contains("\"limit\":6"));
    assert!(text_of(&f.call("get_top_processes", json!({"limit": "9"}))).contains("\"limit\":6"));
    assert_eq!(
        error_of(&f.call("get_top_processes", json!({"sort_by": "bogus"}))),
        (-32603, "sort_by must be 'cpu', 'memory' or 'gpu'.")
    );
}

#[test]
fn history_and_profiles_are_native_and_honour_the_data_dir() {
    let f = fixture();
    assert_eq!(text_of(&f.call("get_history", json!({}))), "[]");
    assert_eq!(
        text_of(&f.call("list_profiles", json!({}))),
        r#"{"profiles":[]}"#
    );
    let data = f.tmp.path().join("d");
    std::fs::create_dir_all(&data).unwrap();
    std::fs::write(data.join("history.ndjson"), "{\"action\":\"a\",\"timestamp\":\"2026-11-19T08:30:00Z\",\"result\":\"success\",\"requested_value\":0.123456}\n{\"action\":\"b\",\"timestamp\":\"2026-11-19T08:30:00Z\",\"result\":\"success\"}\n").unwrap();
    std::fs::write(
        data.join("profile-p.json"),
        "{\"name\":\"p\",\"createdAt\":1,\"updatedAt\":2}",
    )
    .unwrap();
    let call = |tool: &str, args: Value| {
        f.ask_with("full", Some(&data), &json!({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":tool,"arguments":args}}).to_string()).unwrap()
    };
    assert_eq!(
        text_of(&call("get_history", json!({"limit": 1}))),
        r#"[{"action":"b","result":"success","timestamp":816769800}]"#
    );
    assert!(
        text_of(&call("get_history", json!({"limit": "x"})))
            .contains("\"requested_value\":0.123456"),
        "a bad limit means the default of 100"
    );
    assert_eq!(
        text_of(&call("list_profiles", json!({}))),
        r#"{"profiles":[{"created_at":1,"name":"p","updated_at":2}]}"#
    );
}

#[test]
fn ai_usage_tool_uses_only_the_runner_port() {
    let mut f = fixture();
    let runner = symcockpit_testkit::symbrain::FakeSymbrain::replying(
        r#"{"schema_version":1,"providers":[]}"#,
    );
    f.app.services.usage_runner = Box::new(runner);
    let text = text_of(&f.call("get_ai_usage", json!({}))).to_owned();
    let results: Value = serde_json::from_str(&text).unwrap();
    assert_eq!(results.as_array().unwrap().len(), 14);
    assert!(
        results[0]["error"]
            .as_str()
            .unwrap()
            .starts_with("AI usage unavailable. symbrain did not report")
    );
}

/// The app passes its enabled providers: symbrain is asked for those only, and
/// no other provider's row, argument or credential reference appears (#394).
#[test]
fn ai_usage_providers_argument_narrows_the_symbrain_call() {
    let mut f = fixture();
    let runner = std::rc::Rc::new(symcockpit_testkit::symbrain::FakeSymbrain::replying(
        r#"{"schema_version":1,"providers":[]}"#,
    ));
    f.app.services.usage_runner = Box::new(SharedRunner(runner.clone()));
    let text = text_of(&f.call("get_ai_usage", json!({"providers": ["openrouter"]}))).to_owned();
    let results: Value = serde_json::from_str(&text).unwrap();
    let ids: Vec<&str> = results
        .as_array()
        .unwrap()
        .iter()
        .map(|r| r["provider_id"].as_str().unwrap())
        .collect();
    assert_eq!(ids, ["openrouter"]);
    let calls = runner.calls.borrow();
    assert_eq!(calls.len(), 1);
    let (args, env) = &calls[0];
    assert_eq!(
        args,
        &["usage", "--output", "json", "--providers", "openrouter"]
            .map(String::from)
            .to_vec()
    );
    assert!(
        env.keys()
            .all(|k| !k.ends_with("_API_KEY") || k.starts_with("OPENROUTER")),
        "no credential reference for an unselected provider: {env:?}"
    );

    // Nobody selected: nothing is asked at all.
    let empty = text_of(&f.call("get_ai_usage", json!({"providers": []}))).to_owned();
    assert_eq!(empty, "[]");
    assert_eq!(runner.calls.borrow().len(), 1);

    // An unknown ID is a usage error, not a silent all-provider read.
    let bad = f.call("get_ai_usage", json!({"providers": ["nope"]}));
    assert!(bad.to_string().contains("unknown provider 'nope'"), "{bad}");
    assert_eq!(runner.calls.borrow().len(), 1);
}

/// Recorded-history consent is the app's (#454): the app agent's `run_spec`
/// passes it to symbrain, while an MCP client sending the same arguments gets
/// no history flag and no history.
#[test]
fn ai_usage_history_consent_reaches_symbrain_only_from_the_app() {
    let mut f = fixture();
    let report = r#"{"schema_version":1,"providers":[{"id":"claude","display_name":"Claude","configured":true,"auth_status":{"status":"available","detail":"x"},"error":"","snapshot":{"provider_id":"claude","meters":[],"fetched_at":"2026-11-20T10:00:00Z","source":"oauth"},"history":{"status":"no_data"}}]}"#;
    let runner = std::rc::Rc::new(symcockpit_testkit::symbrain::FakeSymbrain::replying(report));
    f.app.services.usage_runner = Box::new(SharedRunner(runner.clone()));
    let args = json!({"providers": ["claude"], "history": ["claude"], "history_only": ["claude"]});
    let flags = |call: usize| -> Vec<String> {
        runner.calls.borrow()[call]
            .1
            .keys()
            .filter(|k| k.contains("_HISTORY"))
            .cloned()
            .collect()
    };

    let mcp: Value = serde_json::from_str(text_of(&f.call("get_ai_usage", args.clone()))).unwrap();
    assert!(mcp[0].get("history").is_none(), "{mcp}");
    assert!(flags(0).is_empty(), "MCP cannot opt in: {:?}", flags(0));

    let config = Config::default();
    let ctx = Context {
        config: &config,
        paths: &f.app.paths,
        data_dir: &f.app.paths.data_dir,
        data_dir_override: None,
        env: &f.app.env,
        services: &f.app.services,
    };
    let spec = symcockpit_contract::commands()
        .iter()
        .find(|c| c.name == "ai-usage")
        .unwrap();
    let app = Server::new(&f.app, &ctx)
        .run_spec(spec, args.as_object().unwrap())
        .unwrap();
    assert_eq!(app[0]["history"], json!({"status": "no_data"}));
    assert_eq!(
        flags(1),
        [
            "SYMBRAIN_USAGE_CLAUDE_HISTORY",
            "SYMBRAIN_USAGE_CLAUDE_HISTORY_ONLY"
        ]
    );

    // A provider without recorded history is a usage error, not a silent read.
    let bad = Server::new(&f.app, &ctx).run_spec(
        spec,
        json!({"providers": ["openrouter"], "history": ["openrouter"]})
            .as_object()
            .unwrap(),
    );
    assert!(bad.is_err());
    assert_eq!(runner.calls.borrow().len(), 2);
}

/// #453: the app agent asks Brain for one row per local login; an MCP client
/// cannot turn that on and keeps the default one-row-per-provider contract.
#[test]
fn ai_usage_accounts_all_reaches_symbrain_only_from_the_app() {
    let mut f = fixture();
    let report = r#"{"schema_version":1,"providers":[
      {"id":"claude","display_name":"Claude","configured":true,"account_label":"claude-1a2b3c4d","auth_status":{"status":"available","detail":"x"},"error":"","snapshot":{"provider_id":"claude","meters":[],"fetched_at":"2026-11-20T10:00:00Z","source":"oauth"}},
      {"id":"claude","display_name":"Claude","configured":true,"account_label":"claude-9f8e7d6c","auth_status":{"status":"available","detail":"x"},"error":"","snapshot":{"provider_id":"claude","meters":[],"fetched_at":"2026-11-20T10:00:00Z","source":"oauth"}}
    ]}"#;
    let runner = std::rc::Rc::new(symcockpit_testkit::symbrain::FakeSymbrain::replying(report));
    f.app.services.usage_runner = Box::new(SharedRunner(runner.clone()));
    let args = json!({"providers": ["claude"], "accounts": "all"});

    let mcp: Value = serde_json::from_str(text_of(&f.call("get_ai_usage", args.clone()))).unwrap();
    assert_eq!(
        mcp.as_array().unwrap().len(),
        1,
        "MCP keeps the default single row"
    );
    assert!(mcp[0].get("account_label").is_none());
    let mcp_args = runner.calls.borrow()[0].0.clone();
    assert!(!mcp_args.iter().any(|a| a == "--accounts"), "{mcp_args:?}");

    let config = Config::default();
    let ctx = Context {
        config: &config,
        paths: &f.app.paths,
        data_dir: &f.app.paths.data_dir,
        data_dir_override: None,
        env: &f.app.env,
        services: &f.app.services,
    };
    let spec = symcockpit_contract::commands()
        .iter()
        .find(|c| c.name == "ai-usage")
        .unwrap();
    let app = Server::new(&f.app, &ctx)
        .run_spec(spec, args.as_object().unwrap())
        .unwrap();
    assert_eq!(app.as_array().unwrap().len(), 2);
    assert_eq!(app[0]["provider_id"], "claude");
    assert_eq!(app[0]["account_label"], "claude-1a2b3c4d");
    assert_eq!(app[1]["account_label"], "claude-9f8e7d6c");
    assert_eq!(
        runner.calls.borrow()[1].0,
        [
            "usage",
            "--output",
            "json",
            "--accounts",
            "all",
            "--providers",
            "claude"
        ]
    );

    let bad = Server::new(&f.app, &ctx)
        .run_spec(
            spec,
            json!({"providers": ["claude"], "accounts": "many"})
                .as_object()
                .unwrap(),
        )
        .unwrap_err();
    assert!(
        bad.to_string().contains("accounts must be 'one' or 'all'"),
        "{bad}"
    );
    assert_eq!(runner.calls.borrow().len(), 2);
}

struct SharedRunner(std::rc::Rc<symcockpit_testkit::symbrain::FakeSymbrain>);

impl symcockpit_core::ai_usage::UsageRunner for SharedRunner {
    fn run(
        &self,
        args: &[String],
        env: &std::collections::BTreeMap<String, String>,
    ) -> Result<symcockpit_core::ai_usage::CommandOutput, symcockpit_core::ai_usage::UsageError>
    {
        self.0.run(args, env)
    }
}

#[test]
fn doctor_and_status_tools_follow_the_ports() {
    let mut f = fixture();
    // Without ports the tools cannot run: unsupported, nothing else is started.
    for (tool, arguments) in [
        ("get_capabilities", json!({})),
        ("get_status", json!({})),
        ("get_top_processes", json!({"sort_by": "gpu", "limit": 3})),
    ] {
        assert_eq!(
            error_of(&f.call(tool, arguments)),
            (
                -32603,
                format!("unsupported: {tool} is not available in this build").as_str()
            )
        );
    }
    // With the hardware port the native doctor answers.
    f.app.services.hardware = Some(Box::new(
        symcockpit_testkit::hardware::FakeHardware::default(),
    ));
    let doctor: Value =
        serde_json::from_str(text_of(&f.call("get_capabilities", json!({})))).unwrap();
    assert_eq!(doctor["tool"], "symcockpit");
    assert_eq!(doctor["capabilities"].as_array().unwrap().len(), 14);
}

#[test]
fn read_tools_without_handler_are_unsupported() {
    let f = fixture();
    for tool in [
        "get_sensors",
        "get_battery",
        "list_displays",
        "get_system_metrics",
        "keep_awake_status",
        "get_brightness",
    ] {
        assert_eq!(
            error_of(&f.call(tool, json!({}))),
            (
                -32603,
                format!("unsupported: {tool} is not available in this build").as_str()
            ),
            "{tool}"
        );
    }
}

#[test]
fn fan_and_charge_tools_without_a_handler_are_unsupported_after_the_argument_check() {
    let f = fixture();
    for (tool, arguments) in [
        ("restore", json!({})),
        ("set_fan", json!({"fraction": 0.25})),
        ("set_charge_limit", json!({"percent": 80})),
        ("set_charge_limit", json!({"percent": "75"})),
        ("clear_charge_limit", json!({})),
    ] {
        assert_eq!(
            error_of(&f.call(tool, arguments.clone())),
            (
                -32603,
                format!("unsupported: {tool} is not available in this build").as_str()
            ),
            "{tool} {arguments}"
        );
    }
}

#[test]
fn write_tool_argument_errors_are_usage_errors() {
    let f = fixture();
    for (tool, arguments, message) in [
        (
            "set_brightness",
            json!({}),
            "Missing required numeric argument 'value'.",
        ),
        (
            "set_fan",
            json!({"fraction": "abc"}),
            "Missing required numeric argument 'fraction'.",
        ),
        (
            "set_fan",
            json!({"fraction": null}),
            "Missing required numeric argument 'fraction'.",
        ),
        (
            "set_charge_limit",
            json!({"percent": 80.5}),
            "Missing required integer argument 'percent'.",
        ),
        (
            "set_charge_limit",
            json!({}),
            "Missing required integer argument 'percent'.",
        ),
        ("save_profile", json!({}), "save_profile requires a name."),
        (
            "load_profile",
            json!({"name": 5}),
            "load_profile requires a name.",
        ),
        (
            "delete_profile",
            json!({}),
            "delete_profile requires a name.",
        ),
        (
            "keep_awake",
            json!({"enabled": true, "duration_seconds": -1}),
            "keep_awake duration_seconds must be non-negative.",
        ),
        (
            "keep_awake",
            json!({"enabled": true, "duration_seconds": 86401}),
            "keep_awake duration_seconds must not exceed 86400 seconds (24 hours).",
        ),
        (
            "keep_awake",
            json!({"enabled": true, "duration_seconds": "x"}),
            "keep_awake duration_seconds must be a number.",
        ),
    ] {
        assert_eq!(
            error_of(&f.call(tool, arguments.clone())),
            (-32603, message),
            "{tool} {arguments}"
        );
    }
}
