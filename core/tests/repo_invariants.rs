//! Mechanical enforcement of repository architecture, design, and security invariants.
//! These tests replace prose rules previously kept in AGENTS.md, DESIGN.md, PRODUCT.md,
//! docs/ARCHITECTURE.md, docs/CONVENTIONS.md, and docs/adr/.

use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet, VecDeque};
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

/// Parses `Cargo.lock` into `package_name -> direct dependency names`.
fn lock_graph(root: &Path) -> BTreeMap<String, Vec<String>> {
    let text = fs::read_to_string(root.join("Cargo.lock")).expect("read Cargo.lock");
    let mut graph: BTreeMap<String, Vec<String>> = BTreeMap::new();
    let mut current: Option<String> = None;
    let mut in_deps = false;

    for raw in text.lines() {
        let line = raw.trim();
        if line == "[[package]]" {
            current = None;
            in_deps = false;
            continue;
        }
        if let Some(rest) = line.strip_prefix("name = \"")
            && let Some(name) = rest.strip_suffix('"')
        {
            current = Some(name.to_string());
            graph.entry(name.to_string()).or_default();
            in_deps = false;
            continue;
        }
        if line == "dependencies = [" {
            in_deps = true;
            continue;
        }
        if in_deps {
            if line == "]" {
                in_deps = false;
                continue;
            }
            if let Some(quoted) = line.strip_prefix('"').and_then(|s| s.strip_suffix("\",").or_else(|| s.strip_suffix('"')))
                && let Some(dep_name) = quoted.split_whitespace().next()
                && let Some(pkg) = current.as_ref()
            {
                graph.entry(pkg.clone()).or_default().push(dep_name.to_string());
            }
        }
    }
    graph
}

fn transitive_deps(graph: &BTreeMap<String, Vec<String>>, root_pkg: &str) -> BTreeSet<String> {
    let mut seen = BTreeSet::new();
    let mut queue = VecDeque::new();
    queue.push_back(root_pkg.to_string());
    while let Some(pkg) = queue.pop_front() {
        if let Some(deps) = graph.get(&pkg) {
            for dep in deps {
                if seen.insert(dep.clone()) {
                    queue.push_back(dep.clone());
                }
            }
        }
    }
    seen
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

fn non_comment_lines(source: &str) -> Vec<(usize, &str)> {
    source
        .lines()
        .enumerate()
        .map(|(i, line)| (i + 1, line.split("//").next().unwrap_or("")))
        .collect()
}

#[test]
fn headless_crates_have_no_ui_dependencies() {
    let graph = lock_graph(&repo_root());
    let forbidden = ["gpui", "cocoa", "objc2-app-kit", "objc2-ui-kit"];
    for crate_name in ["inkling-core", "inkling-books", "inkling-mcp", "inkling-sync", "inkling-ffi"] {
        let deps = transitive_deps(&graph, crate_name);
        for bad in forbidden {
            assert!(
                !deps.contains(bad),
                "{crate_name} must not depend on UI framework crate `{bad}`"
            );
        }
    }
}

#[test]
fn uniffi_stays_in_ffi_crate() {
    let graph = lock_graph(&repo_root());
    for crate_name in ["inkling-core", "inkling-books", "inkling-mcp", "inkling-sync"] {
        let deps = transitive_deps(&graph, crate_name);
        assert!(
            !deps.contains("uniffi"),
            "{crate_name} must not depend on `uniffi`; FFI bindings belong in `ffi/` only"
        );
    }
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
fn apple_views_use_palette_and_keep_red_for_changes() {
    let root = repo_root();
    let mut files = Vec::new();
    walk_files(&root.join("apple/Inkling"), "swift", &mut files);
    assert!(!files.is_empty());

    let forbidden_colors = [
        "Color.red",
        "Color.green",
        "Color.blue",
        "Color.orange",
        "Color.pink",
        "Color.purple",
        "Color.yellow",
        "Color.accentColor",
        "#colorLiteral",
        "UIColor.system",
        "NSColor.system",
    ];
    let no_destructive_files = ["AccountSettingsView.swift", "SettingsView.swift", "ProfileView.swift"];

    for file in files {
        let name = file.file_name().and_then(|n| n.to_str()).unwrap_or("");
        let src = fs::read_to_string(&file).expect("read swift source");
        for (line_no, code) in non_comment_lines(&src) {
            if name != "Palette.swift" {
                for token in forbidden_colors {
                    assert!(
                        !code.contains(token),
                        "{}:{line_no} uses hardcoded system color `{token}`; use Palette tokens from Looks.colors",
                        file.display()
                    );
                }
            }
            if no_destructive_files.contains(&name) {
                assert!(
                    !code.contains("role: .destructive"),
                    "{}:{line_no} uses `role: .destructive`; red is reserved for diff changes, so settings actions stay in Ink",
                    file.display()
                );
            }
        }
    }
}

/// The lines of a shared Swift file that an iPhone build compiles.
fn iphone_lines(source: &str) -> Vec<(usize, &str)> {
    // Each open `#if`: whether iPhone builds this branch, or `None` when the condition isn't a platform.
    let mut open: Vec<Option<bool>> = Vec::new();
    let mut kept = Vec::new();
    for (line_no, code) in non_comment_lines(source) {
        let line = code.trim();
        if let Some(condition) = line.strip_prefix("#if ").or_else(|| line.strip_prefix("#elseif ")) {
            if line.starts_with("#elseif") {
                open.pop();
            }
            open.push(match condition {
                "os(macOS)" | "!os(iOS)" | "canImport(AppKit)" => Some(false),
                "os(iOS)" | "!os(macOS)" | "canImport(UIKit)" => Some(true),
                _ => None,
            });
        } else if line == "#else" {
            if let Some(branch) = open.last_mut() {
                *branch = branch.map(|builds| !builds);
            }
        } else if line == "#endif" {
            open.pop();
        } else if !open.contains(&Some(false)) {
            kept.push((line_no, code));
        }
    }
    kept
}

/// `text` up to the bracket that closes its call, or to the end of its first argument.
fn argument(text: &str, whole_call: bool) -> &str {
    let mut depth = 0;
    for (at, c) in text.char_indices() {
        match c {
            '(' | '[' => depth += 1,
            ')' | ']' if depth == 0 => return &text[..at],
            ')' | ']' => depth -= 1,
            ',' if depth == 0 && !whole_call => return &text[..at],
            _ => {}
        }
    }
    text
}

/// Whether an argument is written as a number. Zero, the Mac's own value, a share of a named value
/// (`side / 4`, `side * (1 - done)`) and a comparison (`side > 44`) are fine.
fn has_raw_number(argument: &str) -> bool {
    let mut text = argument.to_string();
    for mac in [".mac(", "mac: "] {
        while let Some(at) = text.find(mac) {
            let end = text[at..].find([')', ',']).map_or(text.len(), |end| at + end);
            text.replace_range(at..end, "");
        }
    }
    let mut before = ' ';
    let mut chars = text.char_indices().peekable();
    while let Some((at, c)) = chars.next() {
        let starts = c.is_ascii_digit() && !before.is_alphanumeric() && before != '_' && before != '.' && before != '$';
        if !starts {
            before = c;
            continue;
        }
        let number: String = text[at..].chars().take_while(|c| c.is_ascii_digit() || *c == '.').collect();
        let sharing_or_comparing = text[..at].trim_end_matches([' ', '(']).ends_with(['*', '/', '<', '>', '=']);
        if !sharing_or_comparing && number.parse::<f64>().is_ok_and(|n| n != 0.0) {
            return true;
        }
        while chars.peek().is_some_and(|(_, c)| c.is_ascii_digit() || *c == '.') {
            chars.next();
        }
        before = '0';
    }
    false
}

/// SwiftUI only: the reading and writing pages set their own text at the size the writer picked.
#[test]
fn iphone_views_take_sizes_gaps_corners_and_motion_from_design() {
    // (what it is, how it's written, whether every argument counts, where to look instead)
    let type_sizes = "a `TypeSize`: `.font(.inter(.body))`, or page, title, reading, small, caption";
    let spaces = "`Space`: tight 4, near 8, row 12, inset 16, page 20, group 24, end 32";
    let corners = "`Corner.mark` or `Corner.card`, or a `Capsule` or `Circle` for a control";
    let motion = "`InklingMotion`: touch, place, paper, page, or reduced under Reduce Motion";
    let rules = [
        (".inter(", false, type_sizes),
        (".serif(", false, type_sizes),
        (".system(size: ", false, type_sizes),
        ("cornerRadius: ", false, corners),
        ("cornerRadius = ", false, corners),
        ("spacing: ", false, spaces),
        (".padding(", true, spaces),
        (" EdgeInsets(", true, spaces),
        ("(EdgeInsets(", true, spaces),
        (".contentMargins(", true, spaces),
        (".listSectionSpacing(", true, spaces),
        ("duration: ", false, motion),
        ("withDuration: ", false, motion),
    ];
    let curves = [".snappy", ".bouncy", ".smooth", ".spring(", ".linear(", ".easeIn", ".easeOut"];

    let apple = repo_root().join("apple");
    let mut files = Vec::new();
    walk_files(&apple.join("Inkling"), "swift", &mut files);
    walk_files(&apple.join("ShareExtension"), "swift", &mut files);
    files.sort();
    let mut strays = Vec::new();
    for file in &files {
        let name = file.strip_prefix(&apple).expect("file is under apple/").to_string_lossy().into_owned();
        if name.starts_with("Inkling/Design/") || name.starts_with("Inkling/Mac/") {
            continue;
        }
        let source = fs::read_to_string(file).expect("read swift source");
        for (line_no, code) in iphone_lines(&source) {
            let raw = rules.iter().find(|(call, whole, _)| {
                code.match_indices(call).any(|(at, _)| has_raw_number(argument(&code[at + call.len()..], *whole)))
            });
            let token = raw.map(|rule| rule.2).or_else(|| curves.iter().any(|c| code.contains(c)).then_some(motion));
            if let Some(token) = token {
                strays.push(format!("apple/{name}:{line_no} `{}`: use {token}", code.trim()));
            }
        }
    }
    assert!(strays.is_empty(), "{} raw values outside apple/Inkling/Design:\n{}", strays.len(), strays.join("\n"));
}

#[test]
fn mcp_tools_and_protocol_versions_stay_in_sync_between_local_and_worker() {
    let root = repo_root();
    let tools_json: Value =
        serde_json::from_str(&fs::read_to_string(root.join("mcp/tools.json")).expect("read mcp/tools.json"))
            .expect("parse mcp/tools.json");
    let local_tools_src = fs::read_to_string(root.join("mcp/src/tools.rs")).expect("read mcp/src/tools.rs");
    let worker_mcp_src = fs::read_to_string(root.join("server/src/mcp.ts")).expect("read server/src/mcp.ts");

    // Exempted tools are checked bidirectionally so implementing one forces removing the stale exemption.
    let worker_exempt = ["list_highlights"];
    let tools = tools_json.as_array().expect("mcp/tools.json is an array");
    assert!(!tools.is_empty());
    for tool in tools {
        let name = tool["name"].as_str().expect("tool has name");
        assert!(
            local_tools_src.contains(&format!("\"{name}\" =>")),
            "mcp/tools.json defines `{name}` but mcp/src/tools.rs does not dispatch it"
        );
        let worker_dispatches = worker_mcp_src.contains(&format!("case \"{name}\":"));
        if worker_exempt.contains(&name) {
            assert!(
                !worker_dispatches,
                "server/src/mcp.ts now dispatches `{name}`; remove the stale exemption from core/tests/repo_invariants.rs"
            );
        } else {
            assert!(
                worker_dispatches,
                "mcp/tools.json defines `{name}` but server/src/mcp.ts does not dispatch it"
            );
        }
    }

    let local_lib = fs::read_to_string(root.join("mcp/src/lib.rs")).expect("read mcp/src/lib.rs");
    let local_versions = local_lib
        .lines()
        .find(|l| l.contains("pub const VERSIONS"))
        .and_then(|l| l.split('=').nth(1))
        .expect("mcp/src/lib.rs defines VERSIONS")
        .trim()
        .trim_start_matches('&')
        .trim_end_matches(';');
    let worker_versions = worker_mcp_src
        .lines()
        .find(|l| l.contains("export const VERSIONS"))
        .and_then(|l| l.split('=').nth(1))
        .expect("server/src/mcp.ts defines VERSIONS")
        .trim()
        .trim_end_matches(';');
    assert_eq!(
        local_versions, worker_versions,
        "MCP protocol VERSIONS drifted between mcp/src/lib.rs and server/src/mcp.ts"
    );
}

#[test]
fn native_snapshot_steps_are_named_not_numbered() {
    let root = repo_root();
    let mut files = Vec::new();
    walk_files(&root.join("apple/Snapshots"), "swift", &mut files);
    assert!(!files.is_empty());

    for file in files {
        let src = fs::read_to_string(&file).expect("read snapshot swift file");
        for (line_no, code) in non_comment_lines(&src) {
            for prefix in ["\"light-", "\"dark-", "\"\\(name)-"] {
                if let Some(pos) = code.find(prefix) {
                    let rest = &code[pos + prefix.len()..];
                    let first_digit = rest.bytes().next().is_some_and(|b| b.is_ascii_digit());
                    assert!(
                        !first_digit,
                        "{}:{line_no} uses a numbered snapshot step; name snap steps descriptively without leading numbers",
                        file.display()
                    );
                }
            }
        }
    }
}
