{
  description = "Rust development environment";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";
    rust-overlay.url = "github:oxalica/rust-overlay";
    rust-overlay.inputs.nixpkgs.follows = "nixpkgs";
    git-hooks.url = "github:cachix/git-hooks.nix";
    git-hooks.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      nixpkgs,
      rust-overlay,
      git-hooks,
      ...
    }:
    let
      systems = [
        "aarch64-darwin"
        "x86_64-darwin"
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAllSystems =
        f:
        nixpkgs.lib.genAttrs systems (
          system:
          let
            pkgs = import nixpkgs {
              inherit system;
              overlays = [ rust-overlay.overlays.default ];
            };
            rust = pkgs.rust-bin.stable."1.99.1".minimal.override {
              extensions = [
                "clippy"
                "rustfmt"
                "rust-src"
              ];
            };
            preCommit = git-hooks.lib.${system}.run {
              src = ./.;
              hooks = {
                nixfmt.enable = true;
                check-merge-conflicts.enable = true;

                cargo-fmt = {
                  enable = true;
                  name = "cargo fmt";
                  entry = "${rust}/bin/cargo fmt --all -- --check";
                  files = "\\.rs$";
                  pass_filenames = false;
                };

                cargo-clippy = {
                  enable = true;
                  name = "cargo clippy";
                  entry = "${rust}/bin/cargo clippy --all-targets --locked -- -D warnings";
                  files = "\\.rs$|Cargo\\.(toml|lock)$";
                  pass_filenames = false;
                };
              };
            };
          in
          f {
            inherit
              system
              pkgs
              rust
              preCommit
              ;
          }
        );
    in
    {
      checks = forAllSystems (
        { preCommit, ... }: {
          pre-commit-check = preCommit;
        }
      );

      devShells = forAllSystems (
        {
          pkgs,
          rust,
          preCommit,
          ...
        }:
        {
          default = pkgs.mkShellNoCC {
            packages = [ rust ] ++ preCommit.enabledPackages;
            # Swift autolinking requires Apple's SDK and linker.
            shellHook = ''
              ${preCommit.shellHook}
            ''
            + pkgs.lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
              export SDKROOT="$(env -u SDKROOT /usr/bin/xcrun --sdk macosx --show-sdk-path)"
              export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=/usr/bin/cc
              export CARGO_TARGET_X86_64_APPLE_DARWIN_LINKER=/usr/bin/cc
            '';
            RUST_SRC_PATH = "${rust}/lib/rustlib/src/rust/library";
          };
        }
      );
    };
}
