# Repository action limits

The shell hooks evaluate direct `gh pr create` and its built-in alias `gh pr new` under `system.command.execute.v1` and then `code.repository.merge.v1`. Supply both `--repo OWNER/REPO` (or `-R`) and `--head BRANCH` (or `-H`). Without an explicit head, GitHub CLI may push or fork, so the hooks reject the request even in a checkout with a known current branch. Give `--base BRANCH` when branch restrictions apply. Hosted verification also needs a stable tool call ID from the host.

For example, the Claude Code hook receives this pre-action payload.

```json
{"tool_name":"Bash","tool_use_id":"call-example","tool_input":{"command":"gh pr create -R example/repo --base main --head feature --title Change --body Example"}}
```

Typed `git.create_pr`, `git.merge` and `git.push` use the repository policy in the evaluator. A `functions.` prefix or an MCP namespace does not weaken that action: for example, `mcp__github__git.merge` still requires `repo.merge`. An unknown repository verb without an explicit supported action is rejected as invalid tool arguments. The repository branch, capability and configured allowlists apply to the corresponding action. Supply changed-file paths when a path allowlist is configured. A configured PR size limit also requires change evidence. The shell adapter currently supplies target metadata only.

Local verification stops PR creation with `max_prs_per_day`, merging with `max_merges_per_day` or required review, and pushes with `daily_repo_pushes`. Zero is a configured limit. An explicit false review flag disables that flag. The local passport presets include daily PR and merge limits, so those operations are blocked until the operator selects a compatible hosted verifier or explicitly changes the saved restrictions. Setup and upgrade preserve the saved settings.

Quoted arguments are data. The repository shell adapter accepts a limited set of explicit GitHub CLI arguments and rejects ambiguous targets and shell expansion in recognized mutations. Shell authorization still applies to indirect execution. A script, wrapper, alias, Git subprocess, direct HTTP client or generic MCP server can perform operations outside the recognized action boundary. Restrict which commands and tools can run and use GitHub-side protection for effects that need counting independent of the caller. Keep read and mutation permissions scoped to the operations agents need.

The hosted request carries repository evidence and a per-operation idempotency key. An API failure blocks in enforce and warn modes. A shell-mediated operation may add a second verification request. The requests share the ordinary API evaluation time budget. Check the policy IDs, verifier mode, outcomes and correlation field in the audit. Audit totals count policy evaluations. One shell-mediated mutation can produce two entries. Warn output reports policy observations. Local quotas and malformed evidence remain blocking in warn mode. Explicit observe mode follows the hook's observation semantics.

Before claiming hosted quota enforcement, qualify the exact Agent Passport deployment and published guardrails package together. Exercise zero and positive quotas, concurrent operations, replay, required review, unknown evidence, and transport interruption. Passport presence and a successful connectivity check only establish configuration and reachability.

On upgrade, refresh the installed runtime with the framework setup command and verify the repository policy audit entries in an isolated test configuration. On rollback, retain the passport and audit history. Apply GitHub-side restrictions or pause repository mutations while an older runtime is installed. Older packages can omit repository checks for shell-mediated PR creation. Support reports should include the runtime and verifier versions, enforcement mode, policy IDs, reason codes and correlation identifier.
