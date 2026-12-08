{
  description = "Builds the local-config Python package from pyproject.toml + uv.lock with uv2nix; provides a dev shell and Nix/Python/YAML formatting on x86_64-linux.";

  # x86_64-linux only. Keeps `nix flake show` fast and focused on our single
  # target platform. No cross-compilation machinery.
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    pyproject-nix = {
      url = "github:pyproject-nix/pyproject.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    uv2nix = {
      url = "github:pyproject-nix/uv2nix";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    pyproject-build-systems = {
      url = "github:pyproject-nix/build-system-pkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.uv2nix.follows = "uv2nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      pyproject-nix,
      uv2nix,
      pyproject-build-systems,
      ...
    }:
    let
      inherit (nixpkgs) lib;
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};

      workspace = uv2nix.lib.workspace.loadWorkspace { workspaceRoot = ./.; };
      overlay = workspace.mkPyprojectOverlay { sourcePreference = "wheel"; };

      pythonBase = pkgs.callPackage pyproject-nix.build.packages {
        python = pkgs.python3;
      };

      pythonSet = pythonBase.overrideScope (
        lib.composeManyExtensions [
          pyproject-build-systems.overlays.wheel
          overlay
          (final: prev: {
            llama-cpp-python = prev.llama-cpp-python.overrideAttrs (old: {
              # llama-cpp-python ships an sdist and builds with scikit-build-core;
              # the uv2nix build environment needs a CMake/Ninja toolchain.
              nativeBuildInputs =
                (old.nativeBuildInputs or [ ])
                ++ final.resolveBuildSystem {
                  cmake = [ ];
                  ninja = [ ];
                };
            });
          })
        ]
      );

      mkApplication = (pkgs.callPackages pyproject-nix.build.util { }).mkApplication;

      # Build the local Python package from pyproject.toml + uv.lock.
      localPackage = mkApplication {
        venv = pythonSet.mkVirtualEnv "local-config-env" workspace.deps.default;
        package = pythonSet.local-config;
      };

      # Format Nix, Python, and YAML files. With no arguments, format every
      # tracked/untracked (non-ignored) file in the git worktree. Pass file
      # names to format just those. `--check` verifies without writing.
      nixFmt = pkgs.writeShellScriptBin "nix-fmt" ''
        set -euo pipefail

        check=0
        if [ "$#" -gt 0 ] && [ "$1" = "--check" ]; then
          check=1
          shift
        fi

        format_file() {
          f="$1"
          [ -f "$f" ] || return 0
          case "$f" in
            *.nix)
              if [ "$check" -eq 1 ]; then
                nixfmt --check "$f" || return 1
              else
                nixfmt "$f"
              fi
              ;;
            *.py)
              if [ "$check" -eq 1 ]; then
                ruff format --check "$f" || return 1
              else
                ruff format "$f"
              fi
              ;;
            *.yaml|*.yml)
              if [ "$check" -eq 1 ]; then
                yamlfmt -lint "$f" || return 1
              else
                yamlfmt "$f"
              fi
              ;;
          esac
          return 0
        }

        status=0
        if [ "$#" -eq 0 ]; then
          if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
            cd "$(git rev-parse --show-toplevel)"
            while IFS= read -r f; do
              format_file "$f" || status=1
            done < <(git ls-files --cached --others --exclude-standard)
          else
            while IFS= read -r f; do
              format_file "$f" || status=1
            done < <(find . -type f -not -path './.git/*')
          fi
        else
          for f in "$@"; do
            format_file "$f" || status=1
          done
        fi
        exit "$status"
      '';

      nixFmtCheck = pkgs.writeShellScriptBin "nix-fmt-check" ''
        exec ${nixFmt}/bin/nix-fmt --check "$@"
      '';

      devShell = pkgs.mkShell {
        packages = [
          pkgs.uv
          pkgs.python3
          pkgs.git
          pkgs.cmake
          pkgs.ninja
          pkgs.pkg-config
          pkgs.pre-commit
          pkgs.statix
          pkgs.ruff
          pkgs.nixfmt
          pkgs.yamlfmt
          nixFmt
          nixFmtCheck
        ];
        shellHook = ''
          export UV_PYTHON="${pkgs.python3}/bin/python3"
          export UV_PYTHON_DOWNLOADS="never"
          echo "local-config dev shell"
          echo "  nix-fmt                 # format nix, python, and yaml"
          echo "  nix-fmt --check         # verify formatting is clean"
          echo "  nix fmt                 # same as nix-fmt (flake formatter)"
          echo "  ruff check .            # lint python files"
          echo "  ruff format --check .   # verify python formatting"
        '';
      };
    in
    {
      packages = {
        "x86_64-linux" = {
          default = localPackage;
          nix-fmt = nixFmt;
          nix-fmt-check = nixFmtCheck;
        };
      };
      devShells = {
        "x86_64-linux" = {
          default = devShell;
        };
      };
      formatter.x86_64-linux = nixFmt;
      checks.x86_64-linux.formatting = nixFmtCheck;
    };
}
