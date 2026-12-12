---
status: ready
harness: codex
sources:
  - AGENTS.md
  - docs/GITHUB_PROTECTION.md
  - docs/QUICKSTART.md
  - docs/RELEASE.md
publish_files:
  - docs/qualification/repository-protection-v1.json
  - docs/qualification/repository-protection-cleanup-v1.json
aport_decision: ac3bc6f1-6278-4016-8679-cbf4eaa07d48
---

# Report and qualify repository protection state

## Problem

A configured GitHub Guard workflow or passing check does not prove that a branch
is protected. Bypass actors, rule drift, merge queues, stale check versions,
direct pushes and fail-open configuration can all change the actual boundary.
Enterprise operators need bounded authoritative protection evidence and a real
allowed/negative qualification before APort Discovery can describe an
AI-authored change as merge-protected.

## User stories

- As a repository owner, I want required-check and bypass state reported, so that protection claims match native rules.
- As a security reviewer, I want one allowed and one negative merge exercise, so that configuration inspection is not mistaken for enforcement.
- As an APort administrator, I want decisions linked to native outcomes, so that Policy Verify adoption is real but not overstated.
- As a maintainer, I want versioned bounded evidence, so that GitHub integration changes do not silently drift.

## Implementation constraints

- Reuse the existing GitHub action/setup and Policy Verify owners; add no second evaluator, repository database or merge API.
- Depend on the released Agent Passport `enterprise-integration-qualification-receipts` contract for signed release evidence; unsigned or mismatched reports never satisfy capability negotiation.
- Obtain native state through customer-authorized GitHub APIs/OIDC and least-privilege installation access. Never collect source, diffs, comments, secrets or unrestricted paths.
- Reporting is metadata-only and cannot weaken branch rules or turn post-push detection into pre-push prevention.

Software qualification must provide an explicit fixture mode that exercises the real handlers, transport adapters and failure paths with disposable identities and signing material. The Verify commands below use that mode. Approved-live mode requires a separately authorized non-production manifest and owner credentials and must refuse execution without them. Native install/removal and allowed/DENY/unavailable repository exercises remain required before an enterprise protection claim; fixture results never satisfy those live gates.

## Acceptance criteria

- Given release qualification runs, When its evidence is emitted, Then the signed receipt binds the exact repository commit, action/package artifacts, repository-protection contract, qualification manifest, evidence level, signer identity, timestamp and expiry under the shared receipt contract.
- Given a configured repository boundary, When state is reported, Then provider, repository opaque reference, branch/ruleset revision, required check identity/version, enforcement mode, bypass actors/exemptions, merge-queue behavior, protected-path/CODEOWNERS state, last verification and drift are explicit.
- Given missing permission or unsupported rule type, When state is read, Then the capability is partial or unavailable and never labelled protected from workflow configuration alone.
- Given an AI-authored pull request, When evidence is produced, Then actor classification, bot/app identity, workflow run, check run, APort attempt, optional decision and native merge outcome correlate without source, diff, comment or message content.
- Given a disposable repository with approved rules, When an allowed pull request runs, Then merge remains blocked until the exact required APort check succeeds and the resulting decision, check and merge outcome are recorded separately.
- Given DENY or verification unavailable, When a pull request runs, Then the required check prevents merge, no fallback check turns green and native evidence proves the negative result without calling unavailable a decision.
- Given administrator bypass, exempt actor or merge queue, When qualification runs, Then actual behavior and limitation are recorded and protection status reflects the bypass rather than a universal claim.
- Given disposable repository qualification succeeds, fails, times out or is interrupted, When its runner exits or resumes, Then a finally-style postflight revokes tokens, removes or locks test rules/workflows/resources, verifies no remaining merge or mutation authority and emits the cleanup receipt required by the shared qualification contract; unknown cleanup leaves the qualification incomplete.
- Given a direct push trigger, When reported, Then it is labelled after-the-fact detection and cannot satisfy a pre-merge prevention claim.
- Given rule/check version drift, workflow removal, credential revocation or stale evidence, When state changes, Then protection becomes degraded/unknown and the exact repair step appears without changing native rules automatically.
- Given report delivery, When metadata leaves the repository, Then canonical IDs, versions, timestamps and outcome codes are bounded and no token, source path, commit message, diff, log or arbitrary label is sent.
- Given old/new action and server versions, When conformance fixtures run, Then contract digest/capability negotiation yields compatible evidence or explicit unavailable state and never optimistic protection.
- Given a mutation treats a passing check as sufficient, allows DENY merge or calls push detection pre-push, When tests run, Then a named assertion fails before restoration.

## Verify

- `npm test`
- `npm run prepush:check`
- `bash tests/unit/test-github-setup.sh`
- `node scripts/qualify-repository-protection.mjs --mode fixture --manifest qualification/repository-protection-v1.json --report docs/qualification/repository-protection-v1.json`
- `node scripts/qualify-repository-protection.mjs --mode fixture --postflight qualification/repository-protection-v1.json --report docs/qualification/repository-protection-cleanup-v1.json`
- `git diff --check`

## Where to look

- `bin/github.sh`, generated workflow/action contracts and GitHub protection tests
- `docs/GITHUB_PROTECTION.md`, `docs/QUICKSTART.md` and release/version owners
- existing hosted Policy Verify action integration and metadata redaction helpers

## Out of scope

- Replacing branch protection, CODEOWNERS, repository permissions, GitHub App authorization or collaboration-trigger restrictions.
- Reading source/diffs/comments, automatic rule changes, preventing direct pushes without native rules or publishing packages.
