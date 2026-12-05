# Test screenshots

Screens captured automatically by the test scripts (QEMU monitor `screendump`). They are evidence of prototype tests, not of a finished product.

| Screenshot | What it shows |
|---|---|
| ![](01-windows-guest-installing.png) `01-windows-guest-installing.png` | Unattended Windows 11 install into a QEMU/KVM guest (UEFI + TPM, `autounattend.xml`) on the Ubuntu management host, run under nested KVM in WSL2. Took 49 minutes (2026-12-04). |
| ![](02-windows-guest-desktop.png) `02-windows-guest-desktop.png` | The resulting Windows 11 guest, headless with a virtual display, before the guest-side setup script (`go.cmd` → `setup.ps1`) is launched from a virtual CD. The script ran and shut the guest down cleanly (2026-12-04). |
| ![](03-ubuntu-autoinstall-secure-boot.png) `03-ubuntu-autoinstall-secure-boot.png` | Ubuntu Desktop 26.04.1 automated install booting with UEFI Secure Boot enabled (OVMF with Microsoft keys), on a sparse replica of the laptop's internal disk layout. The install landed only in the free gap and left the Windows partitions untouched (2026-12-05). |
