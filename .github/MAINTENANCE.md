# Dependency maintenance

Every repository uses the same setup. When you change one of the files below, change it in all
repositories the same way. Rust repositories use `cargo audit` where the others use `bun audit`.

| Part | Files | What it does |
| --- | --- | --- |
| Renovate | `renovate.json` | Update PRs. Minor, patch, pin, digest, lockfile maintenance and security updates merge automatically once every check is green. Majors and 0.x updates wait for you. New releases wait 3 days; security updates don't wait. |
| CI gate | the CI workflow in `.github/workflows` | `--locked` builds, rustfmt, clippy with `-D warnings`, tests and release builds of the extension and the server. Its green checks are the condition for every automerge. |
| Audit | `.github/workflows/audit.yml`, `.github/scripts/cargo-audit.sh` | Checks every `Cargo.lock` against the RustSec advisory database. On PRs: fails when the change adds vulnerabilities rated high or critical. On the default branch: fails on any such vulnerability. Daily: runs `cargo update` for the vulnerable crates and opens a PR from `audit/cargo-audit-fix`. |
| AI fix | `.github/workflows/ai-fix.yml` | When CI fails on a `renovate/*` or `audit/*` branch, Claude fixes the code in a read-only job. A separate job checks the patch (no workflow, hook or config files, no binaries), pushes it to the branch, labels the PR `ai-fix` and starts CI again. |
| Toolchain | the `Install Rust` steps in `.github/workflows` | Every run installs the current stable Rust with rustup, plus the `wasm32-wasip2` target for the extension. There is no pinned version, so Renovate doesn't update it. |

## One-time setup per repository

- Add the secret `CLAUDE_CODE_OAUTH_TOKEN` (from `claude setup-token`, uses a Claude subscription)
  or `ANTHROPIC_API_KEY`. Without one of them the AI fix only leaves a notice.
- Settings → Actions → General → Workflow permissions: tick "Allow GitHub Actions to create and
  approve pull requests". The audit job needs it to open its PR.

## What you merge yourself

- Major updates and 0.x updates from Renovate.
- PRs labelled `ai-fix`. Renovate never merges a branch someone else committed to.
- The audit PR from `audit/cargo-audit-fix`.

Renovate merges with its own automerge (`platformAutomerge: false`). It merges only when every
check on the PR passed and never when a PR has no checks, so it doesn't depend on branch
protection.

## Limits

- Automerge is only as safe as the tests. The compiler and clippy catch removed APIs; changed
  runtime behaviour needs a test.
- Cargo has no minimum release age like Bun's `minimumReleaseAge`. Renovate waits 3 days before
  it proposes a new release, but lockfile maintenance and the daily audit job (`cargo update`)
  take the newest compatible versions right away.
- `cargo update` stays within the version requirements in `Cargo.toml`. When the only fix is a
  new major (of the crate, or of the crate that depends on it), the audit job fails and lists it
  in its summary; Renovate's major PR or a manual change fixes it.
- About half of the RustSec advisories have no CVSS score. Those count as `unrated` at every
  level. Warnings about unmaintained, unsound or yanked crates never fail the audit.
- Advisories without a fix can be ignored in `AUDIT_IGNORE` in `audit.yml` (space-separated
  RUSTSEC IDs). Remove them once a fix exists.
- A new stable Rust can bring new clippy lints that turn CI red on every branch. That's not a
  dependency update, so the AI fix doesn't run; fix the lints on a branch of your own.
- GitHub turns off scheduled workflows in public repositories after 60 days without activity.
  Renovate's merges count as activity.
