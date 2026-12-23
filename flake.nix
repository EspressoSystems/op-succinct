{
  # Dev shell for building and testing op-succinct locally:
  #
  #   nix develop            # or: nix develop -c <cmd>
  #
  # Notes:
  # - In a git repo, flakes only see tracked files: `git add flake.nix flake.lock`
  #   is required for `nix develop` to work.
  # - rustup installs the toolchain that rust-toolchain.toml asks for on first use.
  # - forge is pinned to the nightly that CI uses (.github/workflows), and downloads the
  #   solc versions it needs on first build.
  # - SP1 is not packaged for nix. The justfile calls ~/.sp1/bin/cargo-prove, so install
  #   it with sp1up; the shell prints the command when it is missing.
  # - Docker is needed for `just build-elfs` and is not provided here.
  description = "Toolchain for op-succinct";

  inputs = {
    # Pinned nixpkgs-unstable (2026-12): go 1.26.12, just 1.59.0, protobuf 36.2.
    nixpkgs.url = "github:NixOS/nixpkgs/1e69be93f90631933f1b6cb823bc985c152d2575";
  };

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      # Official foundry release binaries. The alpine builds are static musl
      # binaries, so they run unpatched from the nix store on any Linux.
      foundryRev = "d592b3e0f142d694c3be539702704a4a73238773";
      foundryAssets = {
        x86_64-linux = { asset = "alpine_amd64"; hash = "sha256-nkoZIe8w37VdOBbiK7+XKXOqpYPVOfrRiNAZ5EFZk8g="; };
        aarch64-linux = { asset = "alpine_arm64"; hash = "sha256-VkBqwjcTEHA1SqRtI5t3sxkO1vJRgK9fUg1pvb5CWhQ="; };
        aarch64-darwin = { asset = "darwin_arm64"; hash = "sha256-OrqGakaRrEYNEGzbgxWJs1PJ2q7e8Ht+FfRcckbN08Q="; };
      };
      foundryFor = pkgs:
        let a = foundryAssets.${pkgs.stdenv.hostPlatform.system};
        in pkgs.stdenvNoCC.mkDerivation {
          pname = "foundry-bin";
          version = "nightly-${foundryRev}";
          src = pkgs.fetchurl {
            url = "https://github.com/foundry-rs/foundry/releases/download/nightly-${foundryRev}/foundry_nightly_${a.asset}.tar.gz";
            hash = a.hash;
          };
          sourceRoot = ".";
          dontBuild = true;
          # Stripping would invalidate the code signature on macOS.
          dontStrip = true;
          installPhase = ''
            mkdir -p $out/bin
            install -m755 forge cast anvil chisel $out/bin/
          '';
        };

      # The SP1 release to suggest, taken from the workspace's sp1-sdk pin.
      sp1Version = nixpkgs.lib.removePrefix "="
        (builtins.fromTOML (builtins.readFile ./Cargo.toml)).workspace.dependencies.sp1-sdk.version;
    in
    {
      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = with pkgs; [
            # Rust, and what its native dependencies need
            rustup
            cmake
            openssl
            pkg-config
            protobuf
            rustPlatform.bindgenHook # libclang and its header search paths
            go_1_26 # sp1-recursion-gnark-ffi, and the e2e tests in tests/
            # Contracts and task running
            (foundryFor pkgs)
            just
            git
            curl
            jq
            zstd # unpacks the contract artifacts for the e2e tests
            python3 # .github/scripts
          ];
          # Fortify needs optimizations, so it breaks cgo and native builds that use -O0.
          hardeningDisable = [ "fortify" ];

          shellHook = ''
            export PATH="$PATH:$HOME/.sp1/bin"
            if [ ! -x "$HOME/.sp1/bin/cargo-prove" ]; then
              echo "SP1 not found. Install it with:" >&2
              echo "  curl -L https://sp1.succinct.xyz | bash && ~/.sp1/bin/sp1up -v ${sp1Version}" >&2
            fi
          '';
        };
      });
    };
}
