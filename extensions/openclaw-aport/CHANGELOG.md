# Changelog - APort OpenClaw Plugin

## 1.0.40

### Patch Changes

- Preserve repository action authority through `functions.` and MCP tool namespaces. Namespaced merge tools require `repo.merge`; unknown repository verbs without explicit supported action evidence fail closed.

## 1.0.39

### Patch Changes

- Keep the OpenClaw plugin and bundled shared reporting runtime in lockstep with the 1.0.39 CLI, libraries and Python distributions. Existing enforcement and reporting opt-in behavior are unchanged.

## 1.0.38

## 1.0.37

### Patch Changes

- Complete optional installation reporting with a protected bounded disk spool,
  detached delivery, shared shell/Node/Python/OpenClaw integration, declared coverage,
  and receipts after committed mode, rotation and removal changes. Preserve
  `not_reported` unless a correlated host completion callback supplies evidence.

  The lockstep patch candidate is 1.0.37 (from 1.0.36). Sandbox qualification remains
  required; publishing follows the normal post-merge release process.

## 1.0.36

## 1.0.35

### Patch Changes

- Normalize hosted session metadata and preserve warn/observe hard-failure boundaries for OpenClaw.

## 1.0.34

### Patch Changes

- Review the OpenClaw plugin against OpenClaw v2026.9.5 (framework drift issue #107): the `before_tool_call` hook name, event fields, and `block`/`blockReason` return shape are unchanged, no deprecated SDK subpaths are imported, and the manifest still validates. Align the README OpenClaw badge with the declared `>=2026.4.11` host floor, document the Node 24.16+ host requirement introduced in OpenClaw 2026.9.3, rewrite `docs/OPENCLAW_COMPATIBILITY.md` as a hook contract matrix with reviewed deprecations and open risks, and add `tests/unit/test-openclaw-plugin-contract.sh` to pin the contract.

## 1.0.33

### Patch Changes

- Ship beta command-hook harnesses for Codex CLI, Gemini CLI, and Goose with stable runtime bundling, shared command mapping, host preflight warnings, warn-mode safety boundaries, and docs/tests.

## 1.0.32

### Patch Changes

- Report hosted runtime enforcement metadata to APort while keeping local/offline evaluation unchanged.

## 1.0.31

### Patch Changes

- 3b01f93: Add GitHub Repository Guard as the first-class setup target, explicit warn-mode enforcement for gradual rollout, framework drift monitoring, and updated hosted/local guardrail docs.

## 1.0.30

### Patch Changes

- Align OpenClaw tool-to-policy mapping with the shared APort mappings for repository and release protection, including `git.*`, `release.publish`, and `git.release`.
- Enforce `code.release.publish.v1` in local plugin mode with `repo.release` capability, semantic-version checks, required release files, repository allowlists, and optional extension allowlists.
- Document the added repository/release policy mappings in the OpenClaw integration docs.

## 1.0.29

## 1.0.28

## 1.0.27

## 1.0.26

## 1.0.25

## 1.0.24

## 1.0.23

### Patch Changes

- Fix the OpenClaw plugin and setup flow for current public OpenClaw releases. This update makes the plugin installer and setup flow more reliable, tightens tool-to-policy mapping for current OpenClaw tools like `message` and MCP bundle tools, normalizes hosted API context for file and message tools, and skips redundant plugin reinstall when the same version is already installed.

All notable changes to the APort OpenClaw plugin will be documented in this file.

## [1.0.22] - 2026-04-13

### Fixed

- Replaced the old shell-spawning runtime with a scanner-safe JavaScript plugin runtime for local and API evaluation.
- Added current OpenClaw compatibility metadata in `package.json` and aligned the hook return shape with the documented `before_tool_call` contract.
- Kept `alwaysVerifyEachToolCall` as a deprecated manifest field so existing installs continue to load during upgrade.
- Updated the public install and migration docs to match the plugin-based OpenClaw path.

## [1.0.21] - 2026-02-19

### Changed - OpenClaw 2026.2 Compatibility

**BREAKING CHANGE**: Updated to OpenClaw 2026.2 plugin architecture

- **Plugin structure**: Migrated from function-based to object-based plugin format
- **TypeScript**: Added `index.ts` as primary entry point (replaces function export from `index.js`)
- **Type safety**: Added TypeScript types from `openclaw/plugin-sdk`
- **Entry point**: Updated `package.json` `openclaw.extensions` to point to `"./index.ts"`

### Added

- `index.ts` - New TypeScript plugin entry point with object-based structure
- `tsconfig.json` - TypeScript configuration for the plugin
- `MIGRATION.md` - Comprehensive migration guide for upgrading to 2026.2
- `CHANGELOG.md` - This file
- TypeScript devDependencies: `@types/node`, `typescript`

### Technical Details

**Old Architecture (< 2026.2):**

```javascript
export default function (api) {
  api.on("before_tool_call", async (event, ctx) => { ... });
}
```

**New Architecture (>= 2026.2):**

```typescript
import type { OpenClawPluginApi } from "openclaw/plugin-sdk";

const plugin = {
  id: "openclaw-aport",
  name: "APort Guardrails",
  description: "...",
  configSchema: { /* ... */ },
  register(api: OpenClawPluginApi) {
    api.on("before_tool_call", async (event, ctx) => { ... });
  },
};

export default plugin;
```

### Compatibility

- **Minimum OpenClaw version**: 2026.2.0
- **Backwards compatibility**: Old `index.js` preserved for legacy OpenClaw versions and test compatibility
- **Configuration**: No changes to `config.yaml` format - existing configurations work as-is

### Testing

- ✅ All 21 unit tests passing
- ✅ Integration tests with guardrail script passing
- ✅ Performance benchmarks maintained
- ✅ Tested with OpenClaw 2026.2.19-2

### Migration

If you're upgrading from OpenClaw < 2026.2, you don't need to change anything. The plugin will automatically use the new architecture when installed with OpenClaw 2026.2+.

If you have local modifications to the plugin, see [MIGRATION.md](./MIGRATION.md) for detailed migration instructions.

### References

- [OpenClaw 2026.2 Plugin Documentation](https://docs.openclaw.ai/tools/plugin)
- [OpenClaw GitHub PR #20874](https://github.com/openclaw/openclaw/pull/20874) - Security updates
- [OpenClaw GitHub PR #20846](https://github.com/openclaw/openclaw/pull/20846) - Agent-based access controls

---

## [1.0.0] - 2026-02-18

### Initial Release

- Function-based plugin for OpenClaw < 2026.2
- Local and API mode support
- before_tool_call and after_tool_call hooks
- Tool name to policy mapping
- Decision integrity verification
- Comprehensive test suite
