# Agent Instructions

## Mandatory Context

Before making changes, read:

- `docs/PROJECT.md`
- `docs/ROADMAP.md`
- Relevant existing implementation files.

These documents define the approved project direction.

## Strict Scope Control

- Implement only what the user explicitly requests.
- Never expand the task independently.
- Never introduce additional requirements or roadmap phases.
- Never perform speculative refactoring.
- Never rewrite working components without a demonstrated defect.
- Never interpret simplification as permission to delete existing functionality.
- Stop and request approval if a necessary change exceeds the approved scope.

## Architecture

- Preserve the existing Ansible-based architecture.
- Ansible is the primary system provisioning mechanism.
- Shell scripts are limited to bootstrap and operational entry points.
- HEI selects the active release for administration. Native Just orchestrates operations and remains available to local projects.
- Reuse existing roles, tasks, templates, configuration and dependencies.
- Do not introduce custom frameworks, orchestration layers or configuration platforms.
- Do not introduce new dependencies without explicit approval.

## Repository Protection

Without explicit user approval, never:

- Delete or rename existing files or directories.
- Remove existing capabilities.
- Change the repository structure.
- Modify public configuration interfaces.
- Modify unrelated Ansible roles.
- Modify historical audit documents.
- Modify Git stashes.
- Reset, revert or rewrite Git history.
- Commit, push or stage changes.

## Implementation Process

1. Inspect the relevant existing code.
2. Identify the concrete problem.
3. Define the minimum required changes.
4. Implement only the approved scope.
5. Run relevant validation.
6. Review the resulting Git diff.
7. Report results and stop.

For tasks affecting multiple architectural components, present the intended file changes before implementation and wait for approval.

## Safety

- Never format, partition or overwrite storage without explicit authorization.
- Never destroy existing application data.
- Never expose credentials or secrets.
- Never interrupt working SSH or network connectivity unnecessarily.
- Never allow SSD-dependent workloads to fall back to microSD.
- Never execute actual provisioning on the development machine.
- Preserve existing security and storage safety checks.

## Validation

- Use existing validation commands and testing tools.
- Do not disable or weaken checks to make validation pass.
- Do not suppress warnings or deprecations.
- Distinguish verified behavior from assumptions.
- Never claim successful hardware verification without actual hardware testing.

## Efficiency

- Avoid repeated full-repository audits.
- Inspect only files relevant to the current task.
- Avoid unnecessary documentation generation.
- Avoid repetitive explanations.
- Do not spend resources investigating unrelated issues.
- Report unrelated findings briefly without implementing fixes.
- Stop when the requested task is complete.

## Communication

- Reports and explanations must be in Ukrainian.
- Source code, comments, technical identifiers and diagrams must be in English.
- Keep responses concise and factual.
- Report changed files, validation results and remaining limitations.
- Do not propose additional work unless requested.

## Mandatory Language Policy

- All communication with the user MUST be in Ukrainian.
- Russian language is strictly prohibited.
- This applies to progress updates, questions,
  implementation plans, explanations and final reports.
- Source code, identifiers, comments and commit
  messages must be written in English.
- Documentation must use English or Ukrainian.
- Maintain separate English and Ukrainian versions of user documentation.
- Technical CLI output must remain in English.
- These rules remain mandatory after context
  compaction, session restoration and task transitions.
- Never infer the response language from typos
  or informal Ukrainian spelling.
- Always use UTF-8 encoding.
