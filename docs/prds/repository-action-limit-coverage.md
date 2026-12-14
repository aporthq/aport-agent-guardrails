---
status: ready
harness: codex
sources:
  - AGENTS.md
  - bin/aport-claude-code-hook.sh
  - bin/aport-guardrail-bash.sh
  - bin/aport-guardrail-api.sh
  - bin/lib/tool-mapping.sh
  - bin/lib/command-hook-adapter.sh
  - packages/core/src/core/tool-pack-mapping.json
publish_files:
  - bin/aport-guardrail-api.sh
  - bin/aport-guardrail-bash.sh
aport_decision: b62d5827-192f-4ade-81fc-003ed70fa491
---

# Enforce or reject configured repository limits in agent hooks

## Problem

December 14, 2026 product feedback reports four PRs despite a one-PR daily limit.
The reviewer used Claude Code, but its installed version and local/API mode
were not supplied. Do not claim the exact customer cause is established.

Using staging `41cb6d24` (package 1.0.39) and a disposable fixture based on
`tests/fixtures/passport.oap-v1.json`, set
`limits["code.repository.merge"].max_prs_per_day` to 1, allow the `gh` command,
and select local/enforce mode in an isolated config directory. Passing this
payload to the real Claude hook four times produced four allows:

```json
{"tool_name":"Bash","tool_input":{"command":"gh pr create --repo example/repro --title Readme --body Description"}}
```

All four session audit records identify `system.command.execute.v1`, not a
repository action. Separately, four calls to the actual local evaluator with
tool `git.create_pr` and valid `pr.create` context all allow under
`code.repository.merge.v1` despite the limit. Relevant hook/evaluator files are
unchanged between current staging and main `d8a4d6c5`. No GitHub command was
executed; these are pre-action hook/evaluator tests.

The benign quoted period, eval word and blockquote cases from the report all
pass this local hook. Those false positives reproduce in Agent Passport's
hosted validator and are owned by its `hosted-shell-command-boundaries` PRD.

## User stories

- As an operator, I want configured limits enforced or explicitly refused, so that an allowed action never hides unsupported enforcement.
- As a developer, I want the evaluated policies and mode visible, so that I can distinguish shell authorization from repository quota coverage.

## Acceptance criteria

- Given the real Claude payload, local evaluator and hosted adapter, when regressions run, then routing and audit assertions prove the intended policy ran. Do not rely on process exit alone: Claude's structured denial can exit zero.
- Given supported repository mutations, when shared adapters classify them, then explicit `gh pr create` and existing typed tools receive both applicable shell and repository checks. Reuse mapping owners across supported harnesses; no per-harness regex forks.
- Given explicit metadata or bounded local Git inspection, when resolving action/repository/branch, then `--repo`, `-R`, `--base`, cwd and supported forms select the actual target. Use no shell evaluation or network mutation for inference. Missing/conflicting/ambiguous mutation context denies under configured restrictions.
- Given quoted prose or indirect shell execution, when classifying it, then literals remain data while substitutions, chains and unsupported aliases/wrappers/scripts retain their constraints. No blanket `gh`, `curl` or MCP grant; document what the enforcement boundary can and cannot count.
- Given hosted mode, when a repository action is checked, then minimal typed evidence and stable per-operation idempotency reach the existing API. Retries preserve keys; distinct actions differ. Both applicable policies must pass; API/policy failure cannot fall back to local allow.
- Given local mode and a daily/stateful or evidence-dependent limit it cannot enforce reliably, when an applicable repository action is requested, then a stable unsupported-limit denial explains hosted setup. Audit `max_prs_per_day`, `max_merges_per_day`, `daily_repo_pushes`, `require_review`/`requires_review`, PR/merge/push and every supported evaluator. No silent omission or per-device imitation of fleet-wide quotas.
- Given legacy/root/namespaced limits and installed presets, when updating, then zero values and saved restrictions are preserved. Explain existing presets' local-mode quota consequence in setup/status/docs and require explicit operator choice before widening; ordinary non-repository tools retain intended behavior.
- Given explicit warn/report-only mode, when outcomes are displayed, then they are labelled observation. Ambiguity, malformed evidence and unsupported enforcement required by AGENTS.md remain hard failures; mandatory audit/crash/timeout behavior is preserved.
- Given an evaluated action, when recording audit/status, then actual mode, policy outcomes, stable correlation and unsupported reason are present without credentials, PR prose, raw commands or private contents. Passport presence alone never establishes active quota enforcement.
- Given the companion Agent Passport quota contract, when qualifying hosted support, then compatible deployed server and published package tests pass before enforcement claims. Local hard denials can ship independently of atomic hosted accounting.
- Given typed routing or unsupported-limit denial removed as a mutation, when regressions run, then a named assertion fails before restoration. Verify pre-push/CI collection, package contents and installed hook copies.
- Given mapping, mode or coverage changes, when delivery is complete, then README, quickstart, security/verification/tool-mapping docs, framework pages, CLI setup/status output, install scripts, templates, examples, package manifests and changelog describe the same supported actions and hosted requirement. Update generated copies through their owner; list every unchanged surface with evidence.
- Given existing installations and passports, when old/new package and server versions interoperate, then namespaced/root limits, explicit zero/false values, warn/enforce modes and unavailable transport retain a conservative result. Record upgrade, rollback, audit, telemetry, latency and user-support side effects; do not silently rewrite local configuration.

## Verify

- `bash tests/unit/test-claude-code-hook.sh`
- `bash tests/unit/test-command-hook-adapter.sh`
- `bash tests/unit/test-tool-pack-mapping.sh`
- `npm test`
- `npm run prepush:check`
- `git diff --check`

Use an isolated config directory and fake passport. Add dedicated repository
limit regressions to the actual runner; stub external transport only at its
boundary. Do not issue real PRs or alter the reviewer's installed hooks/passport.
Test local/enforce, explicit warn, hosted allow/deny/unavailable, retry, absent
context, mode switching and old/new server compatibility. Record exact versions
and observed outcomes before staging-to-main release.
Search docs, package examples and generated mapping copies for each changed
action/limit. Run package-content checks so published hooks match the tested files.

## Delivery boundaries

Draft for review; no ready/start, package release or live installation implied.
Target staging first. Coordinate with the Agent Passport PRDs, but do not attempt
a cross-repository Gallivant chain. No general shell sandbox, new GitHub executor,
client copy of the hosted counter service, or weakening existing default-deny
behavior. No fix for hosted prose parsing is needed in this local evaluator
unless a new local reproduction establishes one.

## Where to look

- `bin/aport-claude-code-hook.sh`, `bin/lib/command-hook-adapter.sh` and `bin/lib/tool-mapping.sh` own routing.
- Local/API guardrail scripts and `packages/core/src/core/tool-pack-mapping.json` own evaluation and shared mapping.
- `tests/unit/test-claude-code-hook.sh` and `tests/unit/test-tool-pack-mapping.sh` supply collected regression patterns.

## Out of scope

- A general shell sandbox, new GitHub executor, local copy of hosted quota storage, customer installations or production release.
