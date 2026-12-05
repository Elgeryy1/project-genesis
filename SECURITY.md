# Security policy

## Supported versions

Project Genesis is a research prototype. There are no releases, no supported versions and no production users. Reports are handled against the current state of the default branch.

Nothing in this repository is ready to protect real data yet. Please do not rely on it for that.

## Reporting a vulnerability

Report vulnerabilities **privately** to the repository owner. Do not open a public issue, pull request or discussion, and do not publish the details elsewhere.

- Preferred: use GitHub's **"Report a vulnerability"** button in this repository's **Security** tab (private vulnerability reporting).
- If that is not available, contact the owner, [Elgeryy1](https://github.com/Elgeryy1), privately through GitHub and ask for a private channel before sharing details.

Please include:

- the component: `genesis-broker`, `genesis-hwmgr`, `genesis-core`, `genesis-netd`, the G-Helper backend client, Genesis Red, or the configuration;
- the version or commit;
- how to reproduce it;
- the impact you see, referring to the scenarios in [`docs/THREAT_MODEL.md`](docs/THREAT_MODEL.md) where they apply.

This is a one-person project, so there is no guaranteed response time.

## Priority scope

- Any way for a guest domain to declare or spoof its identity towards the broker or towards `genesis-hwmgr`.
- Requests that exceed the thermal or electrical envelope of the model's profile, or that write outside the closed sysfs allow-list.
- Powering off the RTX (`dgpu_disable=1`) while it is assigned to a VM.
- Leaks between domains through the broker: files, clipboard, notifications or URLs.
- Forging trust indicators or host-side confirmations.

## Security architecture

See [`docs/SECURITY.md`](docs/SECURITY.md) and [`docs/THREAT_MODEL.md`](docs/THREAT_MODEL.md) (both in Spanish).
