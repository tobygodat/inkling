use std::{env, fs, path::PathBuf};
fn main() {
    let dir = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    println!("cargo:rerun-if-changed=../../../ffi/src/kokoro.rs");
    println!("cargo:rerun-if-changed=../../../ffi/src/kokoro/sound.rs");
    // Drop only UniFFI attributes, capture the raw model output before mastering when INK_RAW_OUT is set.
    let s = fs::read_to_string("../../../ffi/src/kokoro.rs").unwrap()
        .replace("//!", "//")
        .replace(", uniffi::Record", "")
        .replace("#[derive(uniffi::Object)]", "")
        .replace("#[uniffi::export]", "")
        .replace("#[uniffi::constructor]", "")
        .replace("wav(samples, delivery)", r#"
        if let Ok(path) = std::env::var("INK_RAW_OUT") {
            let bytes: Vec<_> = samples.iter().flat_map(|x| x.to_le_bytes()).collect();
            std::fs::write(path, bytes).unwrap();
        }
        wav(samples, delivery)"#);
    fs::write(dir.join("kokoro.rs"), s).unwrap();
    fs::copy("../../../ffi/src/kokoro/sound.rs", dir.join("sound.rs")).unwrap();
}
