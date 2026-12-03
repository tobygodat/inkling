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
    let forbidden = ["gpui", "gpui-kit", "gpui-pre", "gpui-mobile", "cocoa", "objc2-app-kit", "objc2-ui-kit"];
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
    for crate_name in ["inkling-core", "inkling-books", "inkling-mcp", "inkling-sync", "inkling-ui", "inkling-mac"] {
        let deps = transitive_deps(&graph, crate_name);
        assert!(
            !deps.contains("uniffi"),
            "{crate_name} must not depend on `uniffi`; FFI bindings belong in `ffi/` only"
        );
    }
}

#[test]
fn ui_crate_never_reads_the_platform() {
    let root = repo_root();
    let mut files = Vec::new();
    walk_files(&root.join("ui/src"), "rs", &mut files);
    assert!(!files.is_empty());

    let forbidden = ["target_os", "target_vendor", "target_family", "consts::OS"];
    for file in files {
        let src = fs::read_to_string(&file).expect("read ui source");
        for (line_no, code) in non_comment_lines(&src) {
            for token in forbidden {
                assert!(
                    !code.contains(token),
                    "{}:{line_no} reads platform via `{token}`; inkling-ui must take FormFactor as a value",
                    file.display()
                );
            }
        }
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
        ".set_highlights(",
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
fn ui_views_use_theme_tokens_not_raw_colors() {
    let root = repo_root();
    let mut files = Vec::new();
    walk_files(&root.join("ui/src"), "rs", &mut files);

    // Only palette/theme construction, swatch previews, picker rendering, and the cover progress overlay may construct raw colors.
    let allowlist = ["theme.rs", "appearance.rs", "picker.rs", "library.rs"];
    let forbidden = ["rgb(", "rgba(", "hsla("];
    for file in files {
        let name = file.file_name().and_then(|n| n.to_str()).unwrap_or("");
        if allowlist.contains(&name) {
            continue;
        }
        let src = fs::read_to_string(&file).expect("read ui source");
        for (line_no, code) in prod_rust_lines(&src) {
            for token in forbidden {
                assert!(
                    !code.contains(token),
                    "{}:{line_no} constructs raw color `{token}`; use Theme tokens from inkling_core::Appearance::tokens",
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
fn feedback_records_match_id_format_and_contain_no_secrets() {
    let root = repo_root();
    let entries = fs::read_dir(root.join("feedback")).expect("read feedback/");
    let secret_markers = ["#k=", "sk-ant-", "sk-proj-", "AIza"];
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|e| e.to_str()) != Some("json") {
            continue;
        }
        let stem = path.file_stem().and_then(|s| s.to_str()).unwrap_or("");
        let (ts, rand) = stem
            .split_once('-')
            .unwrap_or_else(|| panic!("{} must be named <unix>-<8 base32>.json", path.display()));
        assert!(!ts.is_empty() && ts.bytes().all(|b| b.is_ascii_digit()), "bad timestamp in {}", path.display());
        assert!(
            rand.len() == 8 && rand.bytes().all(|b| matches!(b, b'a'..=b'z' | b'2'..=b'7')),
            "bad base32 id in {}",
            path.display()
        );
        let body = fs::read_to_string(&path).expect("read feedback record");
        for marker in secret_markers {
            assert!(!body.contains(marker), "{} appears to contain a secret (`{marker}`)", path.display());
        }
    }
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
