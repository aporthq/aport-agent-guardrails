---
status: ready
harness: codex
sources:
  - AGENTS.md
  - docs/ENTERPRISE_DEVICE_DEPLOYMENT.md
  - docs/SECURITY_MODEL.md
  - docs/RELEASE.md
  - docs/prds/existing-agent-installation-reporting.md
publish_files:
  - docs/qualification/enterprise-enrollment-removal-v1.json
  - docs/qualification/enterprise-enrollment-removal-cleanup-v1.json
aport_decision: cb501ea3-235e-47e8-ac71-37cea6eac562
---

# Harden enterprise enrollment and removal

## Problem

The enterprise scripts currently place an organization-scoped issuance key in
endpoint deployment and recommend an unversioned script pipe for the first run.
Local uninstall removes hooks and state but does not prove server credential
revocation or installation retirement. Replace that enterprise path with a
one-use assignment exchange, pinned verified artifacts and reconciled removal
while preserving local/offline Guardrails and shared installer logic.

## User stories

- As an endpoint engineer, I want one-use enrollment, so that organization issuance credentials never reach managed devices.
- As a security reviewer, I want verified pinned artifacts, so that administrator execution has supply-chain evidence first.
- As an operator, I want install, enforce and removal receipts, so that APort can distinguish desired, local and server state.
- As a maintainer, I want one shared core across platforms, so that security behavior does not fork by script.

## Implementation constraints

- Depend on a released Agent Passport one-use enrollment/removal contract and installation-reporting contract digest; missing capability leaves the new path unavailable.
- Depend on the released Agent Passport `enterprise-integration-qualification-receipts` contract for signed release evidence; unsigned or mismatched reports never satisfy capability negotiation.
- Implement shared behavior in `aport-device-core.mjs`; Unix and PowerShell entrypoints remain thin launchers.
- Preserve local mode and authorization latency. Reporting/enrollment failure never weakens or delays a protected tool call.

Software qualification must provide an explicit fixture mode that exercises the real handlers, transport adapters and failure paths with disposable identities and signing material. The Verify commands below use that mode. Approved-live mode requires a separately authorized non-production manifest and owner credentials and must refuse execution without them. Native install/removal and allowed/DENY/unavailable repository exercises remain required before an enterprise protection claim; fixture results never satisfy those live gates.

## Acceptance criteria

- Given release qualification runs, When its evidence is emitted, Then the signed receipt binds the exact repository commit, package/bundle artifacts, enrollment contract, qualification manifest, evidence level, signer identity, timestamp and expiry under the shared receipt contract.
- Given an enterprise assignment token, When deploy/enforce runs, Then the endpoint exchanges it once for the bound random installation/passport references and narrow runtime/reporter credentials without accepting or persisting an organization `issue` key.
- Given enrollment returns passport and assignment metadata, When the client validates the handoff, Then passport reference, target user/framework and authorized assignment/action digest must match the locally received assignment or setup fails closed without installing or re-enrolling.
- Given the same assignment after interruption, When retried, Then shared idempotency reuses the installation/passport instance and never creates duplicates or falls back to a broad credential.
- Given assignment redemption, When the endpoint exchanges the token, Then it proves possession with the contract's bound ephemeral key or authenticated management identity and refuses a bearer token, passport reference or assignment digest that does not match.
- Given an earlier enrollment response may have been lost, When the bound endpoint receives a replacement credential generation, Then it validates the same installation/passport/assignment digest, writes the new generation atomically with protected permissions and never attempts to recover or reuse the revoked generation.
- Given target selection, When an administrator runs the bundle, Then explicit target user/home/framework and management assignment are validated and no serial, machine ID, BIOS ID, hostname or username is transmitted as installation identity.
- Given a released bundle, When enterprise instructions are generated, Then version is pinned, artifact is downloaded before execution and signed manifest, SHA-256, provenance and SBOM evidence are verified; an unversioned `curl | sudo bash` path is not the recommended managed workflow.
- Given Windows, macOS and Linux, When preflight runs, Then architecture, Node/npm/npx, jq or framework-specific prerequisites, network access, target-user context and reporting support return stable specific states.
- Given installation succeeds, When reporting handoff binds, Then metadata-only receipt includes contract/version, framework/adapter version, mode, artifact/config/passport digests and declared boundaries without paths, usernames, serials, prompts, commands, arguments or secrets.
- Given enforce detects missing or stale APort-owned wiring, When repair runs, Then it reapplies the pinned reviewed release idempotently and reports exact local and server state without broadening authority.
- Given target, framework, mode, artifact or assignment state drifts after authorization, When install or enforce would continue, Then it stops and requires a new immutable preview and fresh Policy Verify decision; bulk rollout consumes only a policy-authorized atomic target set.
- Given approved uninstall, When local wiring/state is removed, Then the core attempts an idempotent removal receipt and server runtime/reporter revocation; local cleanup cannot be undone by report failure and unresolved remote state is explicit.
- Given management requests server credential revocation or installation retirement, When the client consumes the removal assignment, Then it validates the canonical operation digest, controller, tenant, exact target/current-state digest, credential generations, scope, idempotency, expiry and rollback/recovery context against the fresh single-use ALLOW association; any mismatch, replay or expiry may complete safe local cleanup but cannot claim or perform authoritative server removal.
- Given offline uninstall, When connectivity returns through an authorized management reconciliation, Then pending receipt/revocation can complete without restoring removed hooks or requiring the old runtime key.
- Given rotated, expired, revoked or wrong-installation credentials, When hooks or reporters use them, Then they cannot re-enroll, read inventory, mutate passport/policy or report for another installation and hosted enforcement keeps existing fail-closed behavior.
- Given old servers or packages, When capability negotiation fails, Then legacy behavior is explicitly labelled, the safer enterprise path remains unavailable and documentation does not claim receipt/revocation guarantees.
- Given a mutation reintroduces the organization issue key, skips artifact verification or marks local removal as fully reconciled, When shared enterprise tests run, Then a named assertion fails before restoration.

## Verify

- `npm test`
- `npm run prepush:check`
- `npm run build`
- `bash tests/unit/test-enterprise-device-scripts.sh`
- `node scripts/qualify-enterprise-enrollment.mjs --mode fixture --manifest qualification/enterprise-enrollment-v1.json --report docs/qualification/enterprise-enrollment-removal-v1.json`
- `node scripts/qualify-enterprise-enrollment.mjs --mode fixture --postflight qualification/enterprise-enrollment-v1.json --report docs/qualification/enterprise-enrollment-removal-cleanup-v1.json`
- `git diff --check`

## Where to look

- `enterprise-scripts/aport-device-core.mjs`, Unix/PowerShell entrypoints and bundle generator
- reporting owners from `docs/prds/existing-agent-installation-reporting.md`
- `docs/ENTERPRISE_DEVICE_DEPLOYMENT.md`, `docs/RELEASE.md` and enterprise script tests

## Out of scope

- Agent Passport server APIs, MDM products, Discovery console, repository rules or package publication.
- Hardware fingerprint identity, organization issuance credentials on endpoints or deleting retained passport/audit history.
