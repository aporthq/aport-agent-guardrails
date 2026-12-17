# @aporthq/aport-agent-guardrails-langchain

## 1.0.40

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.40
- Move the Node callback adapter to `@langchain/core` 1.5.6 or newer and Node 20 or newer, removing the vulnerable LangSmith, UUID, and Zod dependency chain retained by the 0.3 release line.

## 1.0.39

### Patch Changes

- Updated dependencies [39bf92e]
- Updated dependencies [6eb03d5]
  - @aporthq/aport-agent-guardrails-core@1.0.39

## 1.0.38

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.38

## 1.0.37

### Patch Changes

- Complete optional installation reporting with a protected bounded disk spool,
  detached delivery, shared shell/Node/Python/OpenClaw integration, declared coverage,
  and receipts after committed mode, rotation and removal changes. Preserve
  `not_reported` unless a correlated host completion callback supplies evidence.

  The lockstep patch candidate is 1.0.37 (from 1.0.36). Sandbox qualification remains
  required; publishing follows the normal post-merge release process.

- Provision Node and Python prerequisites before `make test` in CI, run the full
  test job for staging and main, and stop unenrolled hosted Python evaluators from
  launching the Node reporter on every decision, remember and post call. One shared
  Python presence check now gates optional reporting; binding and schema validation
  stay in the shared Node runtime.
- Updated dependencies
- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.37

## 1.0.36

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.36

## 1.0.35

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.35

## 1.0.34

### Patch Changes

- Updated dependencies
- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.34

## 1.0.33

### Patch Changes

- Ship beta command-hook harnesses for Codex CLI, Gemini CLI, and Goose with stable runtime bundling, shared command mapping, host preflight warnings, warn-mode safety boundaries, and docs/tests.
- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.33

## 1.0.32

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.32

## 1.0.31

### Patch Changes

- 3b01f93: Add GitHub Repository Guard as the first-class setup target, explicit warn-mode enforcement for gradual rollout, framework drift monitoring, and updated hosted/local guardrail docs.

### Patch Changes

- Updated dependencies [3b01f93]
  - @aporthq/aport-agent-guardrails-core@1.0.31

## 1.0.30

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.30

## 1.0.29

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.29

## 1.0.28

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.28

## 1.0.27

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.27

## 1.0.26

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.26

## 1.0.25

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.25

## 1.0.24

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.24

## 1.0.23

### Patch Changes

- @aporthq/aport-agent-guardrails-core@1.0.23

## 1.0.22

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.22

## 1.0.21

### Patch Changes

- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.21

## 1.0.15

### Patch Changes

- Add bin executables to framework-specific packages and fix framework argument parsing

  **Main Package (@aporthq/aport-agent-guardrails):**

  - Fix CLI to recognize framework as first positional argument (e.g., `npx @aporthq/aport-agent-guardrails cursor`)
  - Previously framework names were ignored and auto-detection would incorrectly choose claude-code
  - Now correctly parses: cursor, langchain, crewai, openclaw, claude-code, n8n as first argument

  **Framework Packages:**

  - Add bin executables to all framework-specific packages
  - Users can now run: `npx @aporthq/aport-agent-guardrails-cursor`, `npx @aporthq/aport-agent-guardrails-langchain`, etc.
  - Each package wrapper calls the main package with the correct framework argument
  - Fixes npm error "could not determine executable to run"
  - @aporthq/aport-agent-guardrails-core@1.0.15

## 1.0.13

### Patch Changes

- Claude Code integration with security hardening: PreToolUse hook, fail-closed policy, file permission hardening across all frameworks, input validation improvements.
- Updated dependencies
  - @aporthq/aport-agent-guardrails-core@1.0.13
