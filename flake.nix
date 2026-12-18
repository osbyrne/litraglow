{
  description = "Rust development environment";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";
    rust-overlay.url = "github:oxalica/rust-overlay";
    rust-overlay.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { nixpkgs, rust-overlay, ... }:
    let
      systems = [ "aarch64-darwin" "x86_64-darwin" "aarch64-linux" "x86_64-linux" ];
    in {
      devShells = nixpkgs.lib.genAttrs systems (system:
        let
          pkgs = import nixpkgs { inherit system; overlays = [ rust-overlay.overlays.default ]; };
          rust = pkgs.rust-bin.stable."1.99.1".minimal.override {
            extensions = [ "clippy" "rustfmt" "rust-src" ];
          };
        in {
          default = pkgs.mkShellNoCC {
            packages = [ rust ];
            # Swift autolinking requires Apple's SDK and linker.
            shellHook = pkgs.lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
              export SDKROOT="$(env -u SDKROOT /usr/bin/xcrun --sdk macosx --show-sdk-path)"
              export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=/usr/bin/cc
              export CARGO_TARGET_X86_64_APPLE_DARWIN_LINKER=/usr/bin/cc
            '';
            RUST_SRC_PATH = "${rust}/lib/rustlib/src/rust/library";
          };
        });
    };
}
