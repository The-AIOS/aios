# Documentation map

> Moved out of `CLAUDE.md` § Documentation map, which keeps a stub pointing here: a catalogue of the framework's documents is read when someone asks where something is, not by every session. The two rules that sat beside the table stay in `CLAUDE.md`.

When the operator asks *"where is X documented?"* — route by role, don't read every doc:

| Doc | Role | Trigger |
|---|---|---|
| [`README.md`](../README.md) | Value-prop + philosophy | *"Is this for me?"* / *"What does AIOS do?"* |
| [`SETUP.md`](../SETUP.md) | Install + the canonical Claude-driven setup flow | *"How do I install?"* / *"Set up my AI-OS"* |
| [`START-HERE.md`](../START-HERE.md) | Post-clone walkthrough (first 24h) | *"I just cloned, what now?"* |
| [`CLAUDE.md`](../CLAUDE.md) | Behavioral contract — auto-loaded every session | When explaining Claude's behavior |
| [`CHEATSHEET.md`](../CHEATSHEET.md) | Day-to-day operating index | *"Which command for X?"* / *"How do I customize Y?"* |
| [`TOOLS.md`](../TOOLS.md) | Full menu — commands + agents + skills + MCPs | *"Is there a tool for X?"* |
| [`FORTRESS.md`](../FORTRESS.md) | **Containment ladder (6 rungs)** · the agent bus · two-machine architecture | *"How contained am I?"* / *"How do I run agents 24/7?"* |
| [`MODEL-ROUTING.md`](../MODEL-ROUTING.md) | Which model for which task · the non-Claude boundary · judge independence | *"Which model should do this?"* / *"Can I use Gemini/DeepSeek?"* |
| [`SECURITY.md`](../SECURITY.md) | What each surface reaches · **whose identity it acts as** · the update model · what is reviewed and what isn't · **the levers an operator actually holds**, model choice first | *"Is this safe to connect?"* / *"What will this update run?"* / *"does it matter which model I run?"* / any consent question |
| [`GLOSSARY.md`](../GLOSSARY.md) | Plain-language vocabulary for a non-technical operator; flags the `token` / `agent` / `context` collisions | The operator uses a term loosely, or needs to consent to something |

**Plus 2 operator-owned files** Claude reads every session: [`USER.md`](../USER.md) (identity, sources, command overrides) + [`INTENT.md`](../INTENT.md) (trust contract — autonomy per domain).

**Plus contribution/governance:** [`CONTRIBUTING.md`](../CONTRIBUTING.md) — giving work back: which repo, the two flavors, `custom/` first, hygiene, licensing. **Before opening any issue or PR, search open and recently closed ones across The-AIOS org plus the `status: in-progress` work; on a match, comment there instead.** Trigger: *"How do I contribute / upstream this?"*

**Plus 5 reference docs** (linked from the above; route to them on demand):
- [`team-setup.md`](./team-setup.md) — **installing the AIOS with a team**: one page, before the day, the day and the first week, with a check for each step. Trigger: *"how do I set this up for my company?"*
- [`why-these-rules.md`](./why-these-rules.md) — **the stories and measurements behind `CLAUDE.md`**, section by section. Trigger: *"why does this rule exist?"*, or before changing one.
- [`AGENTS.md`](../AGENTS.md) — the **portable operating contract** for non-Claude tools that read the `AGENTS.md` convention (Codex/Cursor/Aider). A derived subset of `CLAUDE.md`; `CLAUDE.md` wins on conflict. Trigger: *"does my other AI tool follow these rules?"*
- [`EXTENSION-MAP.md`](../EXTENSION-MAP.md) — **how to extend AIOS**: the bundled / custom / company three-layer model per infra type + exactly how to add each. Sibling to `TOOLS.md` (that = *what exists*; this = *how to add your own*). Trigger: *"how do I add an agent / skill / plugin / MCP?"*
- [`LICENSE-AUDIT.md`](../LICENSE-AUDIT.md) — the **open-core license boundary**: what's GPL vs vendored-upstream (Apache/MIT) vs private vault vs company-licensed, and the redistribution do's-and-don'ts (e.g. vendored skills keep their own license). Trigger: *"what license governs X / can I redistribute this?"*

**Rule:** when the operator gets disoriented (*"I'm lost"* / *"what is this?"*), invoke [`/agent onboarding-aios`](../agents/aios/personal/onboarding-aios.md) — that agent knows the whole map and walks them through it without lecturing.
