# Roadmap

This is the public summary of [`docs/MASTER_ROADMAP.md`](docs/MASTER_ROADMAP.md) (milestones and gates) and [`docs/PROJECT_STATUS.md`](docs/PROJECT_STATUS.md) (the single source of truth for status). Both are in Spanish. If this file and `PROJECT_STATUS.md` ever disagree, `PROJECT_STATUS.md` wins.

Last synchronized with `PROJECT_STATUS.md`: **2026-12-05**.

<p align="center">
  <img src="docs/assets/roadmap.svg" alt="Project Genesis roadmap: milestones 0 to 12 in three phases (prove it on the G14, build the platform, harden and ship), their status, the architecture decision gates and the blockers" width="100%">
</p>

The diagram is generated from [`docs/assets/generate_roadmap.py`](docs/assets/generate_roadmap.py); update its data together with this file.

## How to read the checkboxes

- `[x]` means `PROJECT_STATUS.md` records it as done, or as run and observed on the laptop. It does **not** mean validated: nothing in the project is validated yet.
- `[ ]` means not done, or only designed, prototyped in code, or tested off the laptop.
- "Validated" requires passing the experiment and gate defined in [`docs/TEST_PLAN.md`](docs/TEST_PLAN.md), with the required repetitions, on the reference laptop.

There are two tracks ([ADR-0009](docs/adr/0009-dos-lineas-de-trabajo.md)):

- **S (portable services):** can be built and tested on any machine and is useful for any final architecture, including the fallback.
- **H (hardware):** needs the G14 running Ubuntu and advances behind decision gates.

Planned order: 0 → 1 → 2 → 3 → 5 (decides the architecture) → 4 → 6/7/8 → 10 → 11 → 12. Track S runs in parallel throughout.

## Blockers that could invalidate the project

| Blocker | Experiment | Status |
|---|---|---|
| RTX alone in its IOMMU group, without ACS override | GPU-0 | Passed for the current BIOS version; to repeat if the BIOS changes |
| RTX (Blackwell) can be reset and reused after its VM stops | GPU-2 | Not measured |
| Battery life with Windows running without a physical GPU | PWR-3 vs BASE-1 | Not measured |
| Sleep with a VM holding the RTX | GPU-4, STAB-1 | Not measured |
| Power limits controllable through sysfs on this model | HW-2 | First read-only look was unfavourable; nothing written yet |
| Looking Glass at 120 Hz on the internal panel | GPU-5 | Not measured |

## Milestones

### 0. Consolidation (S): in progress

- [x] Consolidate the prior research and write new reports (GPU, G-Helper/ASUS on Linux, competing systems)
- [x] Measured read-only inventory of the laptop under Windows
- [x] Revised working architecture and ADRs 0001–0012
- [x] Requirements with identifiers; catalogue of experiments, gates and approval criteria
- [x] Formal hardware API specification (`api/hardware/genesis.hw.v1.schema.json`)
- [x] Logic prototypes of `genesis-hwmgr`, `genesis-core` and `genesis-broker`, with tests
- [x] Diagnostic tools and the C# client for the G-Helper backend
- [x] Choose the management OS base: Ubuntu 26.04 LTS
- [x] Choose the license: GPL-3.0-only ([ADR-0010](docs/adr/0010-licencias.md), decided 2026-12-05)
- [ ] Native Windows baselines: battery (BASE-1) and games (BASE-2)
- [ ] Owner confirms the gate thresholds (G2, G4) **before** any measurement
- [x] Initialize the git repository and enable CI (`.github/workflows/ci.yml`)
- [ ] Final Windows license for the lab VM (a non-activated Windows 11 Pro is used for now)

### 1. G14 audit (H): done

Exit criterion: GPU-0 and HW-1.

- [x] Install Ubuntu 26.04 on an external SSD without touching the internal drive
- [x] First boot on the laptop with Secure Boot enabled; read-only Linux inventory archived (HW-1)
- [x] RTX and its audio function alone in their IOMMU group without ACS override (GPU-0, current BIOS)
- [ ] Suspend testing (moved to milestone 2)
- [ ] Power limits (moved to milestone 2; see the HW-2 blocker)

### 2. Hardware management (H + S): fixed after the first round, second round pending

- [x] `genesis-hwmgr` built on the laptop's Ubuntu and installed as a service, without hardware writes
- [x] G-Helper fork connects to `genesis-hwmgr` and applies a power profile (in WSL, simulated backend)
- [ ] `genesis-hwmgr` runs correctly on the laptop (in the first round it restarted in a loop and G-Helper froze; both fixed in code on 2026-12-05, not yet retested on the laptop)
- [ ] Gate experiments: HW-2, HW-3, HW-4, HW-5, HW-6, GPU-3, PWR-1, PWR-2

### 3. Graphics virtualization (H): in progress

- [x] Windows lab VM with KVM, UEFI Secure Boot (OVMF), emulated TPM 2.0 and virtual graphics, without the RTX
- [ ] RTX passthrough via VFIO
- [ ] Gate experiments: **GPU-2** (decides the fallback ladder), GPU-5, GPU-7

### 4. Visible Windows (H): first version running on the laptop

- [x] Ubuntu host opens the Windows VM automatically and full-screen on the laptop (confirmed by the owner)
- [ ] Audio on the laptop (no host audio driver yet)
- [ ] Laptop Wi-Fi from Windows through Genesis Red and `genesis-netd` (built, not yet tested on the laptop)
- [ ] virtio drivers, guest agent and sound in the VM (built, not yet tested on the laptop)
- [ ] Gate: EXP-1 in the lab, STAB-5

### 5. GPU and power (H): prepared, not tested

- [ ] Gaming mode with the RTX passed to Windows on the laptop (tooling prepared; the first attempt did not reach the RTX)
- [ ] GPU-1 and GPU-2 on the laptop
- [ ] Gates: **G2 performance**, **G3 laptop behaviour (lid, sleep)**, **G4 battery life**

### 6. Orchestrator (S): logic prototype

- [ ] `genesis-core` and `genesis-broker` integrated with libvirt

### 7. Compartmentalization (S + H): designed

- [ ] Personal, Gaming, Work, AI, Disposable and Vault domains
- [ ] Gate **G1 isolation** complete (SEC-1, SEC-2)

### 8. Windows integration (S + H): designed

- [ ] Launcher, windows, taskbar, notifications, clipboard, files and trust indicators
- [ ] Gate: EXP-3 to EXP-5, EXP-9

### 9. Integrated G-Helper (S + H): software prototype

- [ ] G-Helper functions working from the virtualized fork on real hardware (all current functions are tested only against the simulated backend)
- [ ] Authentication of guests to the hardware API (not implemented; the vsock transport is untested)
- [ ] Gate **G5 G-Helper**

### 10. Hardening (S + H): designed

- [ ] Verified boot, encryption, immutable image, signed updates, recovery
- [ ] Gates: SEC-3, SEC-4 and an independent review

### 11. Real use (H): not started

- [ ] Gradually longer daily use with a friction log; one-week endurance test (STAB-6)

### 12. Installable distribution (S): not started, on purpose

- [ ] ISO, installer, diagnostics, compatibility and recovery. This comes only after the architecture is proven.
- [ ] **Research: our own ultra-light host distribution.** Study moving the host from Ubuntu Server to a purpose-built, minimal Linux distribution (only the kernel, drivers and services Genesis needs) to leave as much CPU, memory, battery and GPU headroom as possible to the guests. Ubuntu 26.04 LTS stays the base until this research is measured against it; the decision needs the same gates (G2 performance, G4 battery) and must keep Secure Boot and signed updates. Requested by the owner on 2026-12-05.

## Decision gates

| After | Question | If yes | If no |
|---|---|---|---|
| GPU-0 | Is the RTX alone in its IOMMU group? | Continue (current answer: yes, for the current BIOS) | Fallback architecture F |
| GPU-2 | Can the RTX be reused without rebooting the laptop? | Phase 2 (separate Gaming VM) possible | RTX once per laptop boot |
| PWR-3 | Does Windows without a GPU meet G4? | Continue | Native boot profile on battery, or F |
| G2 | Is gaming performance at or above the minimum? | Virtualized gaming | Native "Console" profile for gaming |
| G3 | Are lid and sleep reliable? | Daily use | F |

Architecture F means native Windows with Hyper-V, with Work, AI and Vault moved to another machine behind the same broker. The full fallback ladder is in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) §5.
