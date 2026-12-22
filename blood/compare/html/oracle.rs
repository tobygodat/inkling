include!(concat!(env!("OUT_DIR"), "/spec.rs"));
fn main() {
    for line in std::io::stdin().lines() {
        let s: String = serde_json::from_str(&line.unwrap()).unwrap();
        let tree = Document::from(s.as_str()).html().to_string();
        println!(
            "{}",
            serde_json::json!([tree, extract(&s, "https://shore.example/page")])
        );
    }
}
