<!-- BEGIN:mandatory-skill-routing -->
# Mandatory Skill Routing (Auto-Activation)

Repository skills live in `.agents/skills/` and load via progressive disclosure. Whenever a task matches any row below, you **MUST** read the matching `SKILL.md` **before** writing code, proposing architecture, or completing verification (skip only for trivial 1-line factual Q&A):

| Task / Context | Required Skill(s) to Read First |
| :--- | :--- |
| Any non-trivial code edit, feature, or refactor | `karpathy-guidelines` |
| Auth, permissions, API routes, database queries, webhooks, CI workflows, secrets, or security reviews | `security-audit` |
| Creating any Pull Request | `automated-pr-creator` |

**Enforcement:** State briefly which skill(s) you loaded when starting work, and follow their checklists without skipping steps.
<!-- END:mandatory-skill-routing -->
