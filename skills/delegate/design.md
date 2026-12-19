# delegate: design and reasons

What the skill does and why. `SKILL.md` is how to use it.

## The job

Hand a tightly scoped, checkable task (summarize these files, extract a list, generate structured data) to another
vendor's frontier agent through its CLI, verify the result deterministically, and give it back as if it were a tool's
return. The point is cost: routine structurable work does not need the calling model's tokens.

## Decisions

- **A dispatcher, one adapter per vendor, and a deterministic post-check.** Adding a vendor is one YAML file and one
  adapter script. The caller never needs to know which vendor answered.
- **Codex first.** Its `--output-schema` is enforced by the service, not by the prompt: given a schema requiring
  `{colors: array<string>}` and the prompt "List 3 colors", it returned exactly that shape with no instruction to. So a
  schema-fittable task needs only a schema check. Its event stream also records each tool command, a finer audit trail
  than a sub-agent's.
- **A timeout on every call.** A schema that conflicts with the prompt ("do not output JSON") deadlocks the model.
- **Refusals look like success** at the process level, so the post-check looks for refusal phrasing, and a schema
  failure is the discriminator for schema tasks.
- **Receipts, one JSON file per call,** in the user's state folder (`$DELEGATE_RECEIPTS_DIR`, else
  `${XDG_STATE_HOME:-~/.local/state}/delegate/receipts`), never in a repo: vendor, model, task class, tokens, outcome,
  duration. They are the evidence for later routing decisions (which task classes pay off, which vendors stay
  reliable).
- **The model is left to the CLI** unless the caller names one: the CLI's own default follows new releases, and a
  hard-coded model would need editing at each.

## Threat model

- **Vendors keep prompts on disk** whatever `--ephemeral` says, so the dispatcher refuses a task holding a long
  token-like string, and refuses a `--cwd` holding `.env`, `secrets.env`, `.aws`, `.gnupg`, `.ssh` or
  `credentials.json`.
- **The foreign agent runs read-only** (`--sandbox read-only`) in the folder given, by default a fresh empty temporary folder removed after the run.
- **Trust floor:** the CLI's own sandbox, enough for one person on their own machine, not for a shared host.

## Not yet

Gemini (it has no schema enforcement, redacts tool output from its stream, and leaves session files and a shadow git
repository behind, so it needs cleanup hooks); passing the caller's session context; running vendors in parallel for
consensus; routing tuned from the receipts.
