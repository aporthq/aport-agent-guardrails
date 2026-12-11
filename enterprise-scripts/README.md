# Enterprise device scripts

Managed deployment and repair are unavailable pending released Agent Passport
enrollment, removal and qualification receipt contracts. Older deploy and
enforce bundles use legacy issuance credentials. Keep organization issuance
credentials off endpoints.

## Local cleanup

Use the uninstall launcher as the explicit target account. Set
`APORT_TARGET_USER`, `APORT_TARGET_HOME`, and `APORT_FRAMEWORK`. Set
`APORT_RESET_SCRIPT` to the absolute path to `bin/aport-reset-framework.sh`
in a locally installed, reviewed Guardrails release. This uses the existing
reset logic through Bash and runs without downloading a package. An optional
`APORT_STATE_DIR` selects the legacy state directory for this installation.

`local=reset_complete remote=unresolved` confirms the local reset and cleanup
of the selected account's legacy state file. Reconcile server credentials and
installation records through authorized management separately. System-owned
legacy state and custom state files require separate administrator cleanup.

## Release artifacts

Download the exact reviewed version before execution. Verify the signed
manifest with a trusted release signer and verify the downloaded artifact's
SHA-256, provenance and SBOM for that version. A checksum-only release
manifest does not qualify a bundle for managed rollout. Keep managed rollout
disabled until all required evidence and server capabilities are available.
