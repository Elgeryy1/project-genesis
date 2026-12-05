# Contributing to Project Genesis

Thanks for your interest. Project Genesis is led by its owner, Gerard Alvear ([Elgeryy1](https://github.com/Elgeryy1)). These rules apply to anyone, person or AI agent, who works in this repository.

The project is at the research and prototype stage (see [`docs/PROJECT_STATUS.md`](docs/PROJECT_STATUS.md)). The most useful contributions right now are reviews of the design and the threat model, bug reports and tests for the existing prototypes, and research with sources.

By taking part you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Before you change anything

1. Read [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md), the [ADRs](docs/adr/) and [`docs/PROJECT_STATUS.md`](docs/PROJECT_STATUS.md).
2. For anything larger than a small fix, open an issue first so the approach can be agreed before you write code.
3. If your change alters a decision, write a new ADR first (see [Proposing an ADR](#proposing-an-adr)).

## Setting up

You need:

| Tool | Used for |
|---|---|
| Rust stable with `clippy` and `rustfmt` (minimum 1.80) | Host services in `services/`. `services/rust-toolchain.toml` selects the channel and components, so rustup installs them for you |
| .NET SDK 10 | C# clients in `clients/` (target `net10.0`, warnings as errors) |
| Python 3.12 | Tools in `tools/` and `services/genesis-netd`. Always run with `python -I` |
| Bash (or Git Bash on Windows) | Linux diagnostic scripts and their tests. CI also runs `shellcheck` |
| PowerShell 7 | Only for the Windows inventory and benchmark scripts |

No other dependencies are needed: the Rust workspace only uses `serde` and `serde_json`, and the C# libraries use no NuGet packages (the tests use xUnit).

Full details: [`docs/DEVELOPMENT_GUIDE.md`](docs/DEVELOPMENT_GUIDE.md).

## Building and testing

```sh
cd services
cargo fmt --all --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
cargo build --release -p genesis-hwmgr   # needed by the C# integration tests
cd ..
dotnet test clients/ghelper-backend
dotnet test clients/genesis-red/tests/Genesis.NetworkClient.Tests
python -I -m unittest discover -s services/genesis-netd/tests
python -I tools/ci/check_status_tables.py .
python -I -m unittest discover -s tools/benchmarks/tests -t tools/benchmarks
bash tools/diagnostics/linux/tests/run-fake-sysfs.sh
bash tools/benchmarks/linux/tests/run-fake-tree.sh
```

None of these touch real hardware. The `genesis-hwmgr` lab server uses a simulated backend by default; its values are placeholders, never measurements.

## Project rules

### Status lives in one place

The status of a requirement is written **only** in `docs/PROJECT_STATUS.md` ([ADR-0001](docs/adr/0001-registro-de-decisiones.md)). CI enforces this with `tools/ci/check_status_tables.py`.

### Nothing is done because it is documented

The status classes are: Not investigated, Investigated, Designed, Prototype, Tested, Validated, Blocked and Discarded. "Validated" requires the measurement on the reference laptop described in [`docs/TEST_PLAN.md`](docs/TEST_PLAN.md).

### Evidence tags

Every technical claim in the documentation carries a tag:

| Tag | Meaning |
|---|---|
| `[MED]` | Measured on the laptop, with the data in `benchmarks/` or `hardware/` |
| `[DOC]` | Official documentation or source code |
| `[COM]` | Community reports |
| `[INF]` | Our own inference |
| `[PREV]` | Claimed by earlier research, not verified |

Do not add invented or unmeasured figures. If something has not been measured, say so.

### Code

- Languages ([ADR-0003](docs/adr/0003-lenguajes.md)): Rust for host services, C# for Windows, Python only for tools.
- Rust stable; `cargo fmt` and `cargo clippy -- -D warnings` must pass with no warnings.
- A test for every security rule.
- No `unsafe` in the services unless an ADR justifies it.
- `overflow-checks = true` also in release builds.
- Protocols: closed schemas (`deny_unknown_fields`), bounded sizes, identity taken from the transport, deny by default. No generic operations and no shell operations.
- Do not copy third-party code with an incompatible license or without recording where it came from. Contributions must be compatible with GPL-3.0-only.

### Language

The internal documentation under `docs/`, code comments and user-facing messages are written in **Spanish (Spain)**. The top-level community files (`README.md`, `ROADMAP.md`, `CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md`) are in English.

## Lab safety on the reference laptop

These rules are mandatory for anyone running anything on real hardware:

- **Never write to the G14's internal NVMe drive.** Ubuntu, VMs and lab data live on an external SSD. Lab disks are identified with the owner by model, serial number and size before every session, and write commands use `/dev/disk/by-id/` paths, never `/dev/sdX` or `/dev/nvmeXnY`.
- **Do not modify BIOS, firmware, Secure Boot keys, the MUX or EC registers** without explicit authorization for that session.
- **Do not weaken isolation** ([ADR-0007](docs/adr/0007-no-debilitar-aislamiento.md)): no ACS override, no unsafe interrupts, no hiding the hypervisor, no disabling VBS in the guest.
- The `sysfs` backend of `genesis-hwmgr` is only used in an authorized session, with the thermal watchdog active and values within the profile limits. Otherwise use the simulated backend.
- Inventories and results must not contain serial numbers, user names or user-profile paths. Review before adding anything to `hardware/` or `benchmarks/`.

## Commits and pull requests

- Commit messages follow the project convention: **in Spanish, in the imperative, and explaining why**. Example: «Añade el recorte de límites con batería en hwmgr».
- One logical change per commit.
- CI must pass.
- A Developer Certificate of Origin (DCO) sign-off is **not** required.
- In the pull request, say which requirements, experiments or ADRs the change affects, and how you tested it.

## Proposing an ADR

1. Copy [`docs/adr/TEMPLATE.md`](docs/adr/TEMPLATE.md) to `docs/adr/NNNN-short-title.md`, using the next free number.
2. Describe the context, the alternatives considered, the decision and its consequences. Cite evidence with the tags above.
3. Open a pull request with the ADR before (or together with) the change it enables.
4. Accepted ADRs are never rewritten. They are superseded or qualified by a new ADR, and only the status line of the old one changes.

## Reporting security issues

Do not open public issues for vulnerabilities. Follow [`SECURITY.md`](SECURITY.md).
