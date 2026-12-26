# Dependency maintenance

Every repository uses the same setup. When you change one of the files below, change it in all
repositories the same way. Rust repositories use `cargo audit` where the others use `bun audit`.

Updates and security fixes are prepared outside GitHub Actions: a nightly job on the maintainer's
server checks this repository, tests every change there with the steps of the CI workflow, and
opens a pull request only when they pass. This keeps update branches from using Actions minutes.

| When | What it does | Branch |
| --- | --- | --- |
| Every night | Runs `cargo audit` on the default branch. Opens a PR right away for critical advisories, and for high ones in packages that run in production. | `deps/security` |
| Monday | Checks for updates of packages, GitHub Actions, Docker images. Opens at most one PR, and none when no update is worth it. Includes the remaining security fixes. | `deps/weekly` |

| Part in this repository | Files | What it does |
| --- | --- | --- |
| CI | the CI workflow in `.github/workflows` | `--locked` builds, rustfmt, clippy with `-D warnings`, tests and release builds of the extension and the server. Runs once more on every PR. |
| Audit gate | `.github/scripts/cargo-audit.sh`, a step in the CI workflow | On PRs: fails when the change adds advisories rated high or critical. |
| Toolchain | the `Install Rust` steps in `.github/workflows` | Every run installs the current stable Rust with rustup, plus the `wasm32-wasip2` target for the extension. There is no pinned version. |
| Renovate | `renovate.json` | Turned off (`"enabled": false`). The file stays so that the Renovate app doesn't open an onboarding PR. |

## Rules

- Nothing merges automatically. Every PR is reviewed and merged by hand.
- New releases wait 3 days. Only security fixes skip the wait.
- Databases and other services with stored data never get a major update in these PRs. They need a
  migration plan.
- GitHub Actions stay pinned to a commit SHA, with the version as a comment.

## Actions minutes

GitHub bills every job for at least one full minute, rounded up per job. Short checks therefore
run as steps in an existing CI job, not as jobs of their own (the audit gate takes ten seconds).

## Limits

- Cargo has no minimum release age like Bun's `minimumReleaseAge`. The 3 days are checked by hand
  against the release date on crates.io.
- `cargo update` stays within the version requirements in `Cargo.toml`. When the only fix is a new
  major, the requirement has to be raised.
- About half of the RustSec advisories have no CVSS score. Those count as `unrated` at every
  level. Warnings about unmaintained, unsound or yanked crates never fail the audit.
- Advisories without a fix can be ignored in `.github/audit-ignore` (one RUSTSEC ID per line,
  `#` starts a comment). CI and the nightly job both read it. Remove them once a fix exists.
- A new stable Rust can bring new clippy lints that turn CI red on every branch.
- macOS and Windows are only tested in CI.
