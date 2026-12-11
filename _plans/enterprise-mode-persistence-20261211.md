# Enterprise enforcement mode persistence

Scope: source fix on `fix/enterprise-enforcement-mode-persistence`, based on GitHub `staging` commit `1d050aed3e1aac3e3afa98613a53f7926a6a146b`. Original development checkout is unchanged. No release, package publication, registry mutation or real device installation is part of this work.

The enterprise core previously dropped the reviewed enforcement mode when loading configuration, storing enrollment state, invoking the framework installer, and writing the shared runtime environment. A scheduled compliance run could therefore erase report-only mode. One shared core serves thin Unix/PowerShell launchers and generated self-contained release bundles; the fix belongs there.

The existing runtime names remain authoritative: `APORT_ENFORCEMENT_MODE`, compatible environment aliases, and the installer's `--enforcement` flag. Managed configuration accepts canonical `enforce`, `warn`, and `observe`, without creating another alias normalizer or changing runtime denial semantics. Precedence is explicit mode, then compatible explicit environment aliases, then stored enterprise mode, then legacy `enforce`. Invalid configured or persisted modes stop before enrollment/API/npx/runtime changes.

The selected mode survives repeated deployment, missing-hook repair and healthy recurring compliance. An explicitly changed mode goes through the existing framework installer, because native framework configuration can override the shared environment file. Credential caching still happens before installer execution to avoid duplicate instance/key issuance. Existing mode changes are persisted only after successful setup; failed promotion retains the prior managed mode and cached credentials. A partial installer failure remains uncertain and requires inspecting the target. Enterprise state is configuration, not a signed installation receipt.

## Verification

- Baseline public script suite: exit 0, `/private/tmp/aport-enterprise-mode-baseline.log`.
- Candidate public script suite: exit 0, `/private/tmp/aport-enterprise-mode-candidate.log`. Adds 12 scenario groups over real thin and generated bundled entrypoints: enforce/warn/observe install, repeated install, missing-hook repair, healthy compliance, failed and successful explicit promotion; legacy state; alias precedence; invalid state/config rejection before side effects. HTTP/npx are isolated fakes; the public script and shared core run unchanged.
- Shared mode-file parser/export test: exit 0, `/private/tmp/aport-enterprise-mode-parser.log`.
- Adjacent set-mode test: both exact baseline and candidate exit 1 at Goose setup because this isolated checkout lacks the `external/aport-spec/oap/passport-schema.json` submodule file. Logs `/private/tmp/aport-enterprise-mode-set-mode-base.log` and `/private/tmp/aport-enterprise-mode-set-mode-candidate.log`; exact setup detail in their corresponding `/private/tmp/aport-enterprise-mode-shared-{base,candidate}-tests/goose-hook-setup.out`. This is a shared dependency block, not a passing test.
- Isolated mutation replaced persisted-mode resolution during compliance with an enforce fallback. Public script regression failed `enterprise state must preserve reviewed warn mode`: `/private/tmp/aport-enterprise-mode-mutation-fyd3vud1/mutation.log`. Candidate source was never mutated.
- Node/Bash syntax, touched-shell shfmt, ShellCheck error-level and `git diff --check` pass.
- No full SDK/adapters suite, live registry enrollment, native Windows execution, sudo account-switch qualification or installed framework action test was run. Generated Unix/PowerShell artifacts and their manifest hashes are checked by the public suite; PowerShell runtime behavior remains unexecuted here.

## Follow-up release boundary

A changeset prepares the existing fixed package release group. The normal release process must publish a new reviewed bundle before Discovery can remove its limitation on report-only managed deployment. Existing published artifacts do not change when this source PR merges.

The pre-existing root-to-user sudo path passes the runtime key in child environment; sudo policy may filter it. The reviewed mode is now explicit in argv, but this source fix does not alter credential forwarding or sudo configuration. Track account-switch credential delivery separately and qualify the exact target policy before a managed rollout. Expanding this mode defect into privilege/credential redesign was deliberately excluded.
