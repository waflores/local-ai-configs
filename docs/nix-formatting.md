# Nix formatting and builds

`flake.nix` is the single Nix entry point. It builds the `local-config` Python
package from `pyproject.toml` + `uv.lock` with **uv2nix**, provides a dev shell,
and defines `nix fmt` for Nix, Python, and YAML. The repo is x86_64-linux only;
there is no cross-compilation or blueprint/treefmt layer.

## Quick reference

```bash
nix build .#default          # build the Python package
nix develop .#default        # enter the dev shell (uv, Python, ruff, nixfmt, yamlfmt)
nix fmt                      # format all .nix, .py, .yaml/.yml files
nix run .#nix-fmt-check      # verify formatting without writing (CI gate)
nix flake check              # evaluate flake outputs and checks
nix flake show               # show flake outputs
```

`nix fmt --check` is not supported by the Nix version in use (it is consumed by
`nix fmt` itself), so the formatting gate is `nix run .#nix-fmt-check`.

## How the package is built

- `uv2nix` reads `uv.lock` and builds the project in Nix, so dependency versions
  are reproducible and no managed-Python download is needed.
- `pyproject.toml` uses the `uv_build` backend. The
  `[tool.uv.build-backend]` section points it at the `llm_manager/` package at the
  repo root; the build backend must be told where the module lives.
- `llama-cpp-python` is an sdist that builds with `scikit-build-core`.
  `[tool.uv] extra-build-dependencies` declares the backend for uv2nix, and the
  `llama-cpp-python` overlay adds `cmake` and `ninja` to the native build inputs.
- `nix build .#default` builds the package plus its runtime dependencies
  (`llama-cpp-python`, `pyyaml`, `sqlalchemy`).

## Formatting

`nix fmt` runs a small `nix-fmt` script that formats:

- `.nix` with `nixfmt`
- `.py` with `ruff format`
- `.yaml`/`.yml` with `yamlfmt`

It walks tracked and untracked non-ignored files in the git worktree (or the
current directory outside a git repo). `nix fmt --check` is not available on the
installed Nix, so the same script is exposed as:

```bash
nix run .#nix-fmt-check   # checks instead of writing
```

The check is also exposed as `checks.x86_64-linux.formatting` and as the
`nix-fmt-check` package. CI runs it explicitly because `nix flake check` on this
Nix version evaluates the check output but does not execute it.

Ruff configuration stays in `pyproject.toml`:

```toml
[tool.ruff.lint]
select = ["B", "D3", "E", "F"]
ignore = ["E501"]
```

## Dev shell

`nix develop .#default` provides `uv`, Python, `git`, `cmake`, `ninja`,
`pkg-config`, `pre-commit`, `statix`, `ruff`, `nixfmt`, `yamlfmt`, and the
`nix-fmt`/`nix-fmt-check` commands. `UV_PYTHON` points at the Nix interpreter and
`UV_PYTHON_DOWNLOADS=never` prevents uv from downloading a managed Python.

## Common gotchas

| Symptom | Cause | Fix |
|---------|-------|-----|
| `nix fmt --check` says `unrecognised flag '--check'` | Nix consumes `--check` before the formatter | Use `nix run .#nix-fmt-check` |
| `CMakeNotFoundError` building `llama-cpp-python` | The overlay no longer adds CMake/Ninja | Keep the `final.resolveBuildSystem` override in `flake.nix` |
| `Expected a Python module at: src/local_config/__init__.py` | `uv_build` cannot find the package | Keep `[tool.uv.build-backend]` with `module-name = "llm_manager"` and `module-root = "."` |
| `check-md-links: command not found` | The old console entry point was removed with the build-backend cleanup | Run `python scripts/check-md-links.py` directly |

## When to edit

- Add a formatter or change its include list in `flake.nix`.
- Change a Ruff rule in `pyproject.toml`.
- Update the uv lock with `uv lock` (then re-run `nix build .#default`).
- After any of these, run `nix fmt`, `nix run .#nix-fmt-check`, and
  `nix build .#default`.