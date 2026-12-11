# Codex provider controls: PR 131 CI follow-up

CI [48832846097](https://github.com/aporthq/aport-agent-guardrails/actions/runs/48832846097)
passed its shell, Python and enterprise bundle steps, then failed the upstream
provider-surface gate on four names. This was independent of the enterprise
state defect. The exact current staging source also lacks those names.

The source owner remains `bin/lib/command-hook-adapter.sh`. Four exact cases now
delegate to its existing bookkeeping branch. No fallback or namespace wildcard
was introduced. Other frameworks and protected command routing are unchanged.

## Primary source and consequence

Reviewed upstream `openai/codex` commit
[`d8aeba040a06d9853b88ad116496c49d00b79d62`](https://github.com/openai/codex/tree/d8aeba040a06d9853b88ad116496c49d00b79d62)
from December 11, 2026:

- `core/src/tools/handlers/environment_info.rs` returns the selected environment's
  status, working directory, shell and permission metadata. It does not read
  arbitrary file contents or execute a command.
- `core/src/tools/handlers/list_agent_models.rs` uses `RefreshStrategy::Offline`
  to list the cached model catalog. It does not spawn an agent.
- `core/src/tools/handlers/request_user_input.rs` exposes the exact namespaced
  name `message_user.request_user_input` and delegates to the host's root-thread
  user prompt.
- `core/src/tools/handlers/request_permissions.rs` exposes
  `permissions.request_permissions` and delegates to the selected environment's
  host-mediated grant. The host still owns permission approval. This classification
  does not authorize subsequent APort-protected actions.

All paths above are under upstream `codex-rs/`. Existing bare prompt names remain
supported. The test payloads are derived from these source schemas, not claimed
as a captured production session. The fixture contains no customer data.

## Verification

The new tests invoke the real installed-shape `bin/aport-codex-hook.sh` entrypoint.
The collected `test-codex-classify-only.sh` wrapper runs them in CI; they are not
an uncollected standalone file.

- Before the mapping change: **4 passed, 5 failed**. Each new name failed the
  empty-success assertion; the chained permission/command test failed at its
  initial permission prompt. Log:
  `/private/tmp/aport-pr131-provider-controls-before-20261211.log`.
- After: **9 passed, 0 failed**. The four names run in enforce, warn and observe
  modes; they produce no authorization receipt. Four neighboring unreviewed
  names still deny. A later `sudo ls` remains denied after the permission prompt.
  Log: `/private/tmp/aport-pr131-provider-controls-after-20261211.log`.
- Upstream drift gate against the reviewed source: **42 extracted names
  classified**, zero failures. This establishes classification, not permission
  to execute all 42 tools. Log:
  `/private/tmp/aport-pr131-provider-surface-after-20261211.log`.
- Independent review repeated the 9 tests and the 42-name check and reviewed
  the upstream handlers and documented consequences.
- Full shared command-hook adapter suite: exit 0 with **465 named successful
  checks**, including Codex, Gemini and Goose behavior and session recovery.
  Log: `/private/tmp/aport-pr131-command-adapter-20261211.log`.
- Isolated mutation control: **9/9 passed** with the unchanged implementation.
  Removing the actual `environment_info` mapping produced **8 passes, 1 failure**:
  `Codex environment_info reaches the real hook as provider control metadata`.
  No served or installed hook was mutated. Logs:
  `/private/tmp/aport-pr131-provider-mutation-control-20261211.log` and
  `/private/tmp/aport-pr131-provider-mutation-20261211.log`.

The first isolated mutation attempt omitted the tool-to-policy mapping dependency
and also failed the later-command assertion. It was not accepted as isolated
evidence. The recorded control and final mutation include the real dependency.

## Boundaries

No native model invocation, host permission grant, customer credential or remote
installation was needed. The change does not broaden APort capabilities, rewrite
historical release evidence, or waive PR 131's protected-path review. Broader
current-head CI and release qualification remain separate gates.
