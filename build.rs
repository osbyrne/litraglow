//! Compiles `src/reload.swift` into a static library. The Swift object autolinks
//! WidgetKit and the Swift runtime (part of macOS since 10.14.4).

use std::env;
use std::path::PathBuf;
use std::process::Command;

fn main() {
    println!("cargo:rerun-if-changed=src/reload.swift");
    let out_dir = PathBuf::from(env::var("OUT_DIR").unwrap());
    let arch = match env::var("CARGO_CFG_TARGET_ARCH").unwrap().as_str() {
        "aarch64" => "arm64".to_owned(),
        other => other.to_owned(),
    };
    // Matches LSMinimumSystemVersion in scripts/bundle.sh.
    let target = format!("{arch}-apple-macos13.0");

    let status = Command::new("xcrun")
        .args([
            "swiftc",
            "-emit-library",
            "-static",
            "-parse-as-library",
            "-O",
        ])
        .args(["-target", &target, "-module-name", "LitraReload"])
        .arg("src/reload.swift")
        .arg("-o")
        .arg(out_dir.join("liblitrareload.a"))
        .status()
        .expect("running xcrun swiftc (is Xcode installed?)");
    assert!(status.success(), "compiling src/reload.swift failed");

    println!("cargo:rustc-link-search=native={}", out_dir.display());
    println!("cargo:rustc-link-lib=static=litrareload");
}
