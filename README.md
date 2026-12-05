<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-dark.svg">
    <img src="docs/assets/logo.svg" width="160" alt="Project Genesis logo">
  </picture>
</p>

<h1 align="center">Project Genesis</h1>

<p align="center"><strong>Windows 11 on the outside, isolated virtual machines underneath: a compartmentalized personal computer that is still a gaming laptop.</strong></p>

<p align="center">
  <a href="https://github.com/Elgeryy1/project-genesis/actions/workflows/ci.yml"><img src="https://github.com/Elgeryy1/project-genesis/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--only-blue" alt="License: GPL-3.0-only"></a>
  <a href="docs/PROJECT_STATUS.md"><img src="https://img.shields.io/badge/status-research%20%2F%20prototype-orange" alt="Status: research / prototype"></a>
</p>

> **Status: research and prototypes.** No architecture has been approved and no decision gate has been measured. Nothing here is ready for daily use. The authoritative, per-requirement status lives in [`docs/PROJECT_STATUS.md`](docs/PROJECT_STATUS.md).

## What it is

Project Genesis is a secure personal-computing platform for one reference laptop, the **ASUS ROG Zephyrus G14 (GA403WP)**:

- **What you see:** real Windows 11 as the everyday desktop, with its Start menu, apps and games.
- **What runs underneath:** an almost invisible Ubuntu management host that keeps personal, gaming, work, AI-agent, disposable and credential-vault environments in separate, hardware-isolated virtual machines.
- **What you keep:** G-Helper-style hardware control, battery life, sleep and performance. These are acceptance conditions, not nice-to-haves.
- **How you game:** the laptop's RTX GPU is never shared or emulated. It is handed **whole** to one gaming environment at a time: a Windows "Game" profile that boots with the RTX passed through (accepted design, not yet tested with the RTX), later possibly a separate Gaming VM, and for anti-cheat titles that refuse VMs a native Windows "Console" boot (proposed, pending the owner's decision). Virtualized gaming is held to a performance gate against native Windows (at least 85 % of native average FPS, a proposed threshold); nothing has been measured yet.

The project reuses mature building blocks (Linux, KVM, QEMU, VFIO, NetworkManager, Looking Glass) and only writes the glue: an orchestrator, an inter-domain broker, a hardware manager with a narrow API, Windows-side clients and a G-Helper backend that talks to the host instead of the firmware.

It is **not** a Linux distribution dressed up as Windows, a custom hypervisor, a way to hide virtualization from anti-cheat or DRM, or (yet) an installable ISO. See [`docs/PROJECT_VISION.md`](docs/PROJECT_VISION.md).

## Why

A typical PC runs browsers, games, developer tools and AI agents inside a single trust boundary. One compromised application can reach documents, passwords, cookies, tokens, SSH keys and repositories it never needed.

Systems that already compartmentalize by domain, such as Qubes OS, are hard to live with for most people: limited GPU performance, compatibility gaps, battery cost and manual VM management. Genesis tries to keep the isolation while hiding the machinery: the user manages applications, not virtual machines, and the host (never a guest) makes every security decision.

Whether that is achievable on a real laptop is exactly what the experiments in [`docs/TEST_PLAN.md`](docs/TEST_PLAN.md) are meant to decide.

## Current status

Research and logic prototypes. In short (details and dates in [`docs/PROJECT_STATUS.md`](docs/PROJECT_STATUS.md)):

- **Research:** prior studies consolidated; new reports on GPU virtualization, G-Helper/ASUS on Linux, and competing systems.
- **Hardware audit:** read-only inventories taken on the laptop under Windows and under Ubuntu (booted from an external SSD). The RTX GPU sits alone in its IOMMU group with the current BIOS, without ACS override.
- **Code:** Rust host services and C# clients with automated logic tests that run without the laptop. They prove the code does what the design says, not that the design works on the hardware.
- **Lab builds on the laptop:** an early Ubuntu host on an external SSD can launch the Windows 11 VM full-screen. This is a lab build, not a validated system: no performance, battery, sleep or isolation gate has been measured yet.
- **Biggest open risks:** whether the RTX (Blackwell) can be released and reused after its VM stops, and what battery life looks like with Windows running without a physical GPU.

## Architecture

Working hypothesis "host compositor, RTX assigned cold" ([ADR-0011](docs/adr/0011-rtx-solo-en-frio.md)). It is **not approved**; the fallback ladder for each failed gate is in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) §5.

<p align="center"><img src="docs/assets/architecture.svg" alt="Project Genesis architecture: G14 hardware, Ubuntu management host running genesis-core, genesis-hwmgr, genesis-broker and genesis-netd, the guest VMs (Windows 11 desktop with the G-Helper virtualized backend, plus proposed Work, AI agents, Disposable and Credential vault domains), and the gaming lane where the whole RTX goes to a Game profile, a future Gaming VM or a native Console boot" width="100%"></p>

Mermaid source: [`docs/assets/architecture.mmd`](docs/assets/architecture.mmd).

Key ideas:

- **Windows is the face; the host is the authority.** Any guest may be compromised down to its kernel, so guests never vouch for their own identity.
- **The RTX is assigned cold.** It is passed to a Windows VM (VFIO) only at VM start and is taken off the bus in Eco mode. In phase 1 a single Windows install has two hardware profiles on the same disk: "Personal" without the RTX and "Game" with it ([ADR-0004](docs/adr/0004-un-windows-en-fase-1.md)).

### Gaming at full GPU performance

Gaming without losing performance is a core goal. The diagram's green lane shows the three ways games get the whole RTX:

| Path | How it works | Status (as the ADRs state it) |
|---|---|---|
| **"Game" profile (phase 1)** | The same Windows disk boots with the whole RTX passed through by VFIO and the Zen 5 cores. Entering game mode restarts Windows, not the laptop (target under 45 s). The picture reaches the internal panel through Looking Glass, or an external monitor on HDMI or the right USB-C port is driven directly by the RTX with native VRR. | [ADR-0011](docs/adr/0011-rtx-solo-en-frio.md): **Accepted (design)**. Tooling prepared, not yet tested with the RTX on the laptop |
| **Gaming VM (phase 2)** | A separate, short-lived Windows VM holds the RTX while the Personal desktop keeps running with less memory, so games and mods stay away from personal data. Requires experiment GPU-2 (the RTX can be reused without rebooting the laptop) and a second Windows license. | [ADR-0004](docs/adr/0004-un-windows-en-fase-1.md): **Accepted**, conditional on GPU-2. Not built |
| **"Console" profile** | Native Windows in dual boot, with no hypervisor: native GPU performance, Dynamic Boost, Advanced Optimus and Modern Standby. The only legitimate path for Vanguard, FACEIT and EA Javelin, which block VMs. Work and Vault are not available in this boot. | [ADR-0012](docs/adr/0012-perfil-consola-nativo.md): **Proposed, pending the owner's decision** |

Virtualized gaming has to pass gate G2 against a native Windows baseline: average FPS at least 85 % and 1 % lows at least 80 % of native, with 95 % as the aspiration (proposed thresholds in [`docs/TEST_PLAN.md`](docs/TEST_PLAN.md) §7). Neither the native baseline nor the virtualized result has been measured yet. If virtualized gaming falls below 70 %, it is dropped and games run in the Console profile.
- **Narrow, typed interfaces.** Guests reach host services only through versioned, closed schemas with bounded frames and deny-by-default policy. There are no generic or shell operations. The hardware contract is [`api/hardware/genesis.hw.v1.schema.json`](api/hardware/genesis.hw.v1.schema.json), described in [`docs/HARDWARE_API.md`](docs/HARDWARE_API.md).
- **No weakening of isolation** for compatibility or speed: no ACS override, no unsafe interrupts, no hiding the hypervisor ([ADR-0007](docs/adr/0007-no-debilitar-aislamiento.md)).

Decisions are recorded as ADRs in [`docs/adr/`](docs/adr/).

## Repository layout

| Path | Contents |
|---|---|
| `docs/` | Project documentation and ADRs (in Spanish) |
| `docs/assets/` | Logo, architecture diagram and test screenshots |
| `api/hardware/` | JSON Schema of the hardware API `genesis.hw/v1` |
| `services/` | Host services. Rust workspace: `genesis-common` (shared framing and types), `genesis-hwmgr` (hardware manager and lab server), `genesis-core` (domain orchestrator logic), `genesis-broker` (inter-domain policy). Python: `genesis-netd` (Wi-Fi management for guests) |
| `clients/ghelper-backend/` | C# client of `genesis.hw/v1` and the ACPI translator used by the G-Helper fork inside the Windows VM |
| `clients/genesis-red/` | C# network client and the "Genesis Red" Windows tray app for the laptop's Wi-Fi |
| `configs/hardware/` | Per-model hardware profiles (`ga403wp.json`) |
| `tools/` | Read-only diagnostics, benchmarking helpers, CI checks, a lab client for `genesis-hwmgr`, and the lab install scripts |
| `hardware/` | Data measured on the reference laptop |
| `benchmarks/` | Measurement results with their metadata |
| `research/` | Prior research, new findings and their consolidation |
| `sbom/` | Software bill of materials per build |

The internal documentation under `docs/` (and most code comments and user-facing messages) is written in **Spanish (Spain)**. The top-level files (`README.md`, `ROADMAP.md`, `CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md`) are in English.

## Build and test

Requirements: Rust stable with `clippy` and `rustfmt` (minimum 1.80; `services/rust-toolchain.toml` selects them), .NET SDK 10, Python 3.12 and Bash. PowerShell 7 is only needed for the Windows inventory and benchmark scripts. See [`docs/DEVELOPMENT_GUIDE.md`](docs/DEVELOPMENT_GUIDE.md).

```sh
# Rust host services
cd services
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
cargo fmt --all --check

# The C# integration tests start the lab server, so build it in release first
cargo build --release -p genesis-hwmgr
cd ..
dotnet test clients/ghelper-backend
dotnet test clients/genesis-red/tests/Genesis.NetworkClient.Tests

# Python service and tools
python -I -m unittest discover -s services/genesis-netd/tests
python -I tools/ci/check_status_tables.py .
python -I -m unittest discover -s tools/benchmarks/tests -t tools/benchmarks

# Shell tools, against fake sysfs trees (Bash or Git Bash)
bash tools/diagnostics/linux/tests/run-fake-sysfs.sh
bash tools/benchmarks/linux/tests/run-fake-tree.sh
```

All of these are logic tests: none of them touches real hardware.

To try the hardware API locally, run the lab server with its **simulated** backend (loopback TCP only; the values it returns are fixed placeholders, not measurements):

```sh
cd services
cargo run -p genesis-hwmgr -- --profile ../configs/hardware/ga403wp.json
python -I ../tools/hwmgr-client/hwclient.py GetCapabilities
```

## Test evidence

Screenshots of the automated installation tests are kept in [`docs/assets/screenshots/`](docs/assets/screenshots/). Raw logs and measured data from the laptop live under [`hardware/`](hardware/); measurement results go to [`benchmarks/`](benchmarks/).

## Roadmap

<p align="center">
  <a href="ROADMAP.md"><img src="docs/assets/roadmap.svg" alt="Project Genesis roadmap: milestones 0 to 12 in three phases (prove it on the G14, build the platform, harden and ship), their status, the architecture decision gates and the blockers" width="100%"></a>
</p>

Milestones, decision gates and their real status, item by item: [`ROADMAP.md`](ROADMAP.md). The detailed Spanish source is [`docs/MASTER_ROADMAP.md`](docs/MASTER_ROADMAP.md).

## Contributing

Read [`CONTRIBUTING.md`](CONTRIBUTING.md) first. In particular: nothing is marked done because it is documented, status is written only in `docs/PROJECT_STATUS.md`, and changes to a decision start with a new ADR. This project follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## Security

Please do not report vulnerabilities in public issues. See [`SECURITY.md`](SECURITY.md) for how to report privately, and [`docs/THREAT_MODEL.md`](docs/THREAT_MODEL.md) for the threat model.

## License

Copyright (C) 2026 Gerard Alvear.

Project Genesis is free software, licensed under the **GNU General Public License v3.0 only** (`GPL-3.0-only`). See [`LICENSE`](LICENSE) and [ADR-0010](docs/adr/0010-licencias.md).

The Genesis fork of [G-Helper](https://github.com/seerge/g-helper) is **not included** in this repository. It is maintained in its own repository and keeps G-Helper's GPL-3.0 license. Windows, NVIDIA drivers and firmware are not redistributed.

Project Genesis is an independent project and is not affiliated with or endorsed by ASUS, Microsoft, NVIDIA or AMD. Product names are trademarks of their respective owners.
