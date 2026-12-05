## What and why

<!-- One or two sentences. Link the issue or ADR if there is one. -->

## How it was tested

<!-- Commands you ran and their result. For hardware-facing changes, say whether it ran on real hardware or only in the lab. -->

## Checklist

- [ ] `cargo fmt`, `cargo clippy -- -D warnings` and `cargo test --workspace` pass (Rust changes)
- [ ] `dotnet test` passes (C# changes)
- [ ] Status changes go only in `docs/PROJECT_STATUS.md` (ADR-0001)
- [ ] No secrets or personal data (serials, MAC addresses, usernames, paths) in code, logs or screenshots
- [ ] Security-relevant behaviour is explained (what a guest can reach, what the host trusts)
