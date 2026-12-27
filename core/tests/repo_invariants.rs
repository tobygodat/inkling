//! What a unit test can't reach: the local MCP server never writes to the library, and every tool
//! the two MCP servers advertise has an answer.

use serde_json::Value;
use std::fs;
use std::path::{Path, PathBuf};

fn repo_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .expect("core/ sits inside the repo root")
        .to_path_buf()
}

fn walk_files(dir: &Path, ext: &str, out: &mut Vec<PathBuf>) {
    let Ok(entries) = fs::read_dir(dir) else { return };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            walk_files(&path, ext, out);
        } else if path.extension().and_then(|e| e.to_str()) == Some(ext) {
            out.push(path);
        }
    }
}

/// Strips `//` line comments and everything after a `#[cfg(test)]` module marker.
fn prod_rust_lines(source: &str) -> Vec<(usize, &str)> {
    let mut out = Vec::new();
    for (idx, line) in source.lines().enumerate() {
        let trimmed = line.trim();
        if trimmed == "#[cfg(test)]" {
            break;
        }
        let code = line.split("//").next().unwrap_or("");
        out.push((idx + 1, code));
    }
    out
}

#[test]
fn mcp_crate_never_writes_to_the_data_folder() {
    let root = repo_root();
    let mut files = Vec::new();
    walk_files(&root.join("mcp/src"), "rs", &mut files);
    assert!(!files.is_empty());

    let forbidden = [
        "fs::write",
        "fs::create_dir",
        "fs::remove_file",
        "fs::remove_dir",
        "File::create",
        "OpenOptions",
        "inkling_books::open",
        "inkling_books::prepare",
        ".set_position(",
        ".set_archived(",
        ".set_inbox(",
        ".edit_highlights(",
        ".join_highlights(",
        ".add(",
    ];
    for file in files {
        let src = fs::read_to_string(&file).expect("read mcp source");
        for (line_no, code) in prod_rust_lines(&src) {
            for token in forbidden {
                assert!(
                    !code.contains(token),
                    "{}:{line_no} calls mutating API `{token}`; inkling-mcp must stay strictly read-only",
                    file.display()
                );
            }
        }
    }
}

#[test]
fn every_advertised_mcp_tool_is_dispatched() {
    let root = repo_root();
    let tools_json: Value =
        serde_json::from_str(&fs::read_to_string(root.join("mcp/tools.json")).expect("read mcp/tools.json"))
            .expect("parse mcp/tools.json");
    let local_tools_src = fs::read_to_string(root.join("mcp/src/tools.rs")).expect("read mcp/src/tools.rs");
    let worker_mcp_src = fs::read_to_string(root.join("server/src/mcp.ts")).expect("read server/src/mcp.ts");

    // The Worker leaves this one out of its own list.
    let worker_exempt = ["list_highlights"];
    let tools = tools_json.as_array().expect("mcp/tools.json is an array");
    assert!(!tools.is_empty());
    for tool in tools {
        let name = tool["name"].as_str().expect("tool has name");
        assert!(
            local_tools_src.contains(&format!("\"{name}\" =>")),
            "mcp/tools.json defines `{name}` but mcp/src/tools.rs does not dispatch it"
        );
        assert!(
            worker_exempt.contains(&name) || worker_mcp_src.contains(&format!("case \"{name}\":")),
            "mcp/tools.json defines `{name}` but server/src/mcp.ts does not dispatch it"
        );
    }
}
