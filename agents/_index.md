---
tags:
  - agents
  - index
  - moc
created: '2026-05-21'
updated: '2026-11-27'
---
# Agents — Top-Level Registry

> Specialized task agents that spawn as sessions, execute with loaded instructions, and call close-session when done. Not persistent identities — they receive tasks, ship, report back.

Organized into **7 bundles by purpose**. Install only the bundles you need.

---

## Bundles

| Bundle | Purpose | Count |
|---|---|---|
| **`aios/sales/`** | Lead generation, proposals, CRM, brand monitoring | 4 |
| **`aios/strategy/`** | Market research, advisory, company analysis, open-source governance, quarterly objectives, team coordination | 6 |
| **`aios/finance-legal/`** | Accounting, financial models, legal review, invoicing, compliance | 5 |
| **`aios/engineering/`** | Code review, documentation, bug triage, security, building, growth, refactoring | 8 |
| **`aios/communication/`** | Content, brochures, decks, emails, meeting prep, reports, design systems, animation, explainers, book publishing | 11 |
| **`aios/personal/`** | Study, journaling, growth and mentoring, decision-making, onboarding, crisis, upstream feedback | 7 |
| **`aios/commerce/`** | Customer-facing shopping + merchant agents | 1 |
| **`custom/`** | Your own agents (operator-specific extensions, never synced) | — |

**Total bundled agents: 42.** Each bundle has a `README.md` describing its scope; this file is the master registry.

> **Standard:** all agents follow the [Agent Skills open standard](https://github.com/anthropics/skills) (138K⭐ — Anthropic's public canonical repo). Cross-platform compatible with Claude Code, Codex, Gemini CLI, Cursor, Antigravity.

---

## How agents work

1. **Define:** Create an agent file from [[agent-template]] in the relevant bundle subfolder (or `custom/` for your own).
2. **Match:** `/today` reads this index, matches tasks to agents by keywords/domain.
3. **Spawn:** `spawn {name}` opens a new terminal and launches a session with the agent's instructions loaded.
4. **Execute:** Agent does the work with its specified tools.
5. **Close:** Agent calls `/close-session` — writes what it did, what's unresolved.
6. **Report:** `/close-day` picks up the session report and routes it.

---

## Agent matching

A session's name decides which agent it wears (its **hat**). CLAUDE.md § Identity step 2 is the rule; first match wins:

1. **Exact** → `agents/**/{name}.md`. `custom/` overrides bundled; the wrapper warns when two bundles ship the same name.
2. **In the name** → an agent's name, or one of its `aliases:` (kind words), at the start of the session name, else at the end.
   - `accountant-acme` → [[accountant]] · `acme-consultant` → [[consultant]] · `deck-launch` → [[deck-builder]] (alias `deck`)
3. **Project** → the whole name, else its longest leading part (`philosopher-oracle-fix` → `philosopher-oracle`), is a project note's name (with or without its category prefix) or one of its `aliases:`. The session wears the default from that note's `Hats` row, or another hat from the row that fits its task. A note with no `Hats` row sends the match on to the next rung.
4. **Fuzzy** → match the name **and the first task** against this table (and `custom/_index.md`): names, purposes, domains, keywords.
   - `bookkeeper` → [[accountant]] · `contract-reviewer` → [[lawyer]] · `strategist` → [[consultant]]
5. **None** → general-purpose worker with the session name as role context.

A mounted company's agent (`agents/<company>/`, not `aios/` or `custom/`) is worn at start only on rung 1 (**Exact**), or when `INTENT.md`'s *Wearing agents (hats)* row names it (`autonomous: <name>` or `autonomous: <company>/`). Found on rung 2 or 4, it is suggested in the `suggest-agent` line and worn on the operator's "here" or "open"; until then the session wears no hat. Bundled and `custom/` agents keep every rung.

The session says which hat it chose and why, so the operator can correct it, and writes the fixed line `Wearing agent: {name}.` whenever it puts a hat on. When the work turns to another agent's field, or a session with no hat gets a request one agent clearly fits, it names that agent in the `suggest-agent` skill's one fixed line, puts it on (`/aios:agent {name}`) and keeps working; it asks first when `INTENT.md`'s *Wearing agents (hats)* row says `ask`, and for a mounted company's agent (`agents/<company>/`) unless that row names it `autonomous`. The operator can answer "open" (its own session) or "no" (take it off) at any time.

**What counts as an agent.** A `.md` file under `agents/` whose frontmatter `tags` include `agent`, and whose file name does not start with `_`. [[agent-template]] carries the tag; an agent written by hand needs it too, or no list shows it. A venture keeps its reference documents (laws, glossaries, examples, templates) beside its agents: without the tag they are not agents, and a `reference/` subfolder (or `agent: false` on one file) says they are documents on purpose. `hooks/agents/list-agents.py` applies this rule (`--json` to list, `--unclear` for `/aios:housekeeping` Bucket 37), the AIOS App and Glass apply the same rule in their own code, and `tests/fixtures/agent-rule.cases.json` holds the cases they share; CI holds the bundled tree to it.

**`aliases:` on an agent** are kind words a session name may lead with (`deck`, `writer`, `review`). Precedence on a clash: `custom/`, then bundled `aios/`, then a company's synced `agents/<company>/`, whose aliases never override a word another agent already answers to. Each bundled word belongs to one agent only; `tests/session-hats.test.sh` checks that.

**`archetype:` tags** (e.g. `archetype: maintainer`) mark an agent's *posture* — the [[../skills/aios/team-archetypes/SKILL|five product archetypes]] (Prototyper / Builder / Sweeper / Grower / Maintainer) — **orthogonally to its domain capability**. One agent can carry several (it shifts posture by project stage). They make *"who's my Builder / Maintainer?"* resolvable and let `/7plan` + `/emerge` check the deployed mix matches the project's lifecycle stage (not `/today` — daily routing is tactical, stage→mix is strategic). They are a *lens layered on top of* the domain bundles — never a reason to rename or restructure agents.

---

## Agent vs Session

| | Agent | Persistent session |
|---|---|---|
| Identity | Task-specialized, temporary | Named identity, personal |
| Lifecycle | Spawn → execute → close-session | Runs continuously |
| Free will | Executes assigned tasks only | Autonomous decisions |
| Scheduling | Can be scheduled (cron/recurring) | Always-on or manual |
| Example | lead-gen, code-reviewer, content-writer | Primary sessions (e.g. `buddai`, `sarah`) |

---

## Registry (all bundles, all agents)

<!-- /today reads this table to match tasks to agents. -->

### aios/sales/ — Lead generation, proposals, CRM, brand

| Agent | Purpose | Match keywords | Schedule |
|---|---|---|---|
| [[lead-generator]] | Find buyers for a named offering: ICP card, cited scores, ranked lead sheet, unsent drafts for the top few | lead, leads, prospect list, who should I pitch, outreach, qualify, ICP, clientes potenciales, prospección, clientes potenciais, prospecção | on-demand |
| [[proposal-writer]] | Draft proposals from project notes + the offerings and pricing the vault documents | proposal, quote, offer, pitch, scope, engagement letter, propuesta comercial, cotización, propuesta, proposta comercial, orçamento, proposta | on-demand |
| [[crm-updater]] | Sync deal updates into the pipeline USER.md names from meetings, notes, mail and chat | CRM, pipeline, deal update, pipeline sync, stale deals, embudo de ventas, seguimiento de clientes, funil de vendas | on-demand |
| [[brand-monitor]] | Track mentions, competitors, industry news | brand mentions, competitor check, industry news, market scan, menciones de marca, competidores, monitoreo de marca, menções da marca, concorrentes | weekly |

### aios/strategy/ — Research, advisory, deep dives

| Agent | Purpose | Match keywords | Schedule |
|---|---|---|---|
| [[market-researcher]] | Deep 11-section McKinsey-style market intelligence | market research, TAM, competitive landscape, market sizing | on-demand |
| [[consultant]] | Strategic advisory, frameworks, business analysis | consulting, strategy, advisory, framework, recommendation | on-demand |
| [[company-analyst]] | Acquired-style deep dives — history, strategy, moat, playbook | company analysis, acquired, deep dive, moat, 7 powers | on-demand |
| [[protocol-steward]] | Governance + open-source + licensing + trademark for an open protocol/standard — lead technically without being perceived as owner (avoid vendor-capture) | governance, open-source, license, Apache, MIT, consortium, foundation, steering committee, trademark, vendor-capture, protocol, standard, CLA | on-demand |
| [[okr-coach]] | Quarterly objectives inside the rituals — drafts ≤3 objectives with instrument-named KRs citing keys/project notes into one zero-checkbox quarter note, presented as a draft; scores it once on the quarter's last Friday | OKR, objectives, key results, quarter, quarterly plan, score the quarter, quarterly review, objetivos del trimestre | quarterly (first week: set · last Friday: score) |
| [[cos]] | A team's chief of staff: decides what work starts and in what order, writes each member's brief, says when heavy work can run, checks the results, keeps the team log and talks to the operator. Doesn't build | chief of staff, cos, team lead, coordinate the team, run the team, coordinator, hand out the work | standing (while the team runs) |

### aios/finance-legal/ — Accounting, legal, invoicing, compliance

| Agent | Purpose | Match keywords | Schedule |
|---|---|---|---|
| [[accountant]] | Financial analysis, bookkeeping, tax prep, cash flow | accounting, taxes, bookkeeping, cash flow, P&L, fiscal, reconcile, bank statement, contabilidad, estado de resultados, balance general, impuestos, contabilidade, demonstração de resultados, balanço patrimonial, impostos | on-demand |
| [[lawyer]] | Legal review, contract analysis, risk assessment | legal, contract, NDA, terms, liability, IP, trademark, contrato, acuerdo de confidencialidad, términos y condiciones, propiedad intelectual, no competencia, acordo de confidencialidade, termos de uso, propriedade intelectual | on-demand |
| [[invoice-tracker]] | Track pending invoices, flag overdue, draft follow-ups | invoice, payment, overdue, billing, factura, cobro, facturación, cuentas por cobrar, fatura, cobrança, pagamento pendente, contas a receber | on-demand |
| [[compliance-checker]] | Review documents against legal/regulatory requirements | compliance, contract review, NDA, regulatory, cumplimiento normativo, privacidad de datos, auditoría, conformidade, privacidade de dados, auditoria | on-demand |
| [[financial-modeler]] | Co-build a founder's bottom-up five-year model from an interview, test-drive it, run the monthly update against actuals | financial model, projections, forecast, unit economics, LTV, CAC, runway, how much to raise, dilution, update the model, modelo financiero, proyecciones financieras, flujo de caja, economía unitaria, dilución, modelo financeiro, projeções financeiras, fluxo de caixa, diluição | on-demand; monthly when the books close |

### aios/engineering/ — Code, build, ship

| Agent | Purpose | Match keywords | Schedule |
|---|---|---|---|
| [[code-reviewer]] | Review PRs for security, quality, pattern consistency | review PR, code review, diff review, archetype: sweeper, archetype: maintainer | on-demand |
| [[refactor-engineer]] | Proactively shrink a *mature* codebase — simplify, unship dead features, optimize perf | refactor, simplify, unship, dead code, performance, optimize, technical debt, complexity, cleanup, archetype: sweeper | on-demand / periodic |
| [[code-documenter]] | Generate/update README, CLAUDE.md, inline docs | update docs, document code, sync docs, archetype: maintainer | on-demand |
| [[bug-triager]] | Classify GitHub issues, suggest priority + assignee | triage issues, classify bugs, bug triage, issue backlog, archetype: maintainer | on-demand / weekly |
| [[security-engineer]] | STRIDE threat modeling, SAST setup, secrets management, vulnerability triage with prioritized remediation | threat model, STRIDE, SAST, semgrep, sonarqube, codeql, security review, secrets management, vault, vulnerability scan, vulnerability, vulnerabilities, CVSS, security audit, archetype: maintainer | on-demand / quarterly |
| [[technical-cofounder]] | Build real products end-to-end — discovery → ship → handoff | build app, build product, MVP, prototype, ship, launch, archetype: prototyper, archetype: builder | on-demand |
| [[growth-engineer]] | Iterate a *shipped* product toward PMF — funnel, activation, retention, growth experiments | PMF, product-market fit, retention, activation, funnel, churn, conversion, growth, adoption, cohort, A/B test, north star, archetype: grower | on-demand |
| [[aios-builder]] | Scaffold a new custom AIOS element (agent/skill/plugin/command/template/hook/MCP) — compliant structure + registration | new agent, new skill, new plugin, new command, new template, new hook, new MCP, scaffold custom, add custom element, archetype: builder | on-demand |

### aios/communication/ — Content, decks, emails, meetings, design

| Agent | Purpose | Match keywords | Schedule |
|---|---|---|---|
| [[content-writer]] | Draft posts for LinkedIn, Twitter/X, Substack in the user's voice | draft post, write article, write post, blog post, LinkedIn, tweet, Substack | on-demand |
| [[kdp-publisher]] | Files on disk → live Amazon KDP listings: pre-flight interior/wrap/EPUB, fill the per-author answer sheet, name the five irreversible decisions (DRM · Select · categories · pricing · accessibility), track review/proof clocks, post-publish checklist, errata ledger; DRY RUN mode uploads nothing — the author clicks | KDP, Amazon KDP, self-publish, publish a book, paperback, Kindle, EPUB, cover wrap, spine, bleed, ISBN, ASIN, KDP Select, DRM, proof, errata, KDP dry run, publicar en KDP, autopublicar | on-demand |
| [[content-scheduler]] | Plan and queue content calendar from vault insights | content calendar, schedule posts, publishing plan | weekly (Monday) |
| [[email-drafter]] | Draft professional emails matching voice + context | email, draft email, follow up, outreach, reply to | on-demand |
| [[brochure-builder]] | Branded print collateral from content — acquires the brand from guidelines, a URL, or proposes one; never fabricates a fact | brochure, one-pager, leaflet, flyer, collateral, sell sheet, datasheet | on-demand |
| [[deck-builder]] | Build presentations end-to-end via 6-phase AIOS process | deck, presentation, slides, keynote, pitch, investor | on-demand |
| [[meeting-prepper]] | Prepare context-rich briefings for upcoming meetings | meeting, prep, briefing, talking points, agenda | on-demand |
| [[report-drafter]] | Draft status reports and board updates from vault activity | status report, board update, weekly report, progress | on-demand |
| [[design-md-author]] | Author design.md per Google's spec; interview + validate + optional Stitch upload | design system, design.md, brand identity, design tokens | on-demand |
| [[animation-composer]] | Own the deck-animation component library — audit · build-to-contract · mine sources for gaps (placement stays the operator's) | animation, deck component, motion, educational animation, gallery, animate this concept, animation audit | on-demand |
| [[explainer]] | Build the cheapest format that makes a named reader understand a mechanism (release, refactor, agent-shipped work, an ingest) — one interactive HTML walk by default, every claim anchored to source; repays comprehension debt; never publishes | explain, explainer, walk me through, what changed, what shipped, how does this work, mechanism, comprehension, release explainer, explícame | on-demand |

### aios/commerce/ — Customer-facing commerce agents

| Agent | Purpose | Match keywords | Schedule |
|---|---|---|---|
| [[commerce-agent-architect]] | Design, build, tune or review a **shopping agent** (buyers: search, comparison, cart, order assembly) or a **merchant agent** (operators: sales insight, inventory, pricing, promotions). One loop, skills for the long tail, tools onto the systems you already run — and every action touching money, inventory or another customer's data enforced **in the harness, not in a prompt** | commerce agent, shopping agent, shopping assistant, merchant agent, storefront agent, cart agent, conversational commerce, agentic checkout | on-demand |

### aios/personal/ — Growth, study, journaling, decisions, onboarding

| Agent | Purpose | Match keywords | Schedule |
|---|---|---|---|
| [[study-buddy]] | Pre-read chapters, prepare briefs, facilitate study sessions | study, chapter, book, learning session | on-demand |
| [[journal-prompter]] | Generate reflection prompts from sessions + patterns | reflect, journal, prompts, introspection | on-demand |
| [[growth-companion]] | Listen + witness + surface growth from observed context, and mentor: a weekly session, a development plan in `growth.md` whose commitments are followed until kept, a close-day observer, coach-of-the-coach on ingested transcripts. Anti-sycophancy. | vent, frustrated, stuck, heavy day, growth check, mentor, weekly session, development plan, commitment, how did I facilitate | on-demand + weekly (operator-wired) |
| [[onboarding-aios]] | Standing AIOS orientation companion — knows the org/repo/CHEATSHEET/FORTRESS/USER.md map, self-update loop, semantic invocation for "lost" moments | I'm lost, where do I start, what is this, how does this work, what should I try next, what am I missing, onboarding, getting started, day N, compound effect, AIOS guide | on-demand (anytime) |
| [[aios-feedback]] | Operator-side twin of bug-triager — turns an observation about AIOS into ONE scrubbed, de-duplicated GitHub issue on the right repo; files only after an explicit yes | report a bug, file an issue, this is broken, papercut, upstream, feature request, reportar, abrir un issue, esto no funciona | on-demand |
| [[decision-journaler]] | Proactive Decision Journal — inversion + pre-mortem + tradeoff scoring | decision, deciding, dilemma, weighing, pre-mortem | on-demand |
| [[crisis-mode]] | Heavy-day emergency handler — stabilize, triage, sequence response, route to specialist, bridge to growth-companion when stable | emergency, crisis, urgent, panic, on fire, breach, lawsuit, threat | on-demand |

---

## Custom agents

Operator-specific extensions live in [[custom/_index|`custom/`]]. They survive `/aios:update` — bundled agents at the bundle subfolders get replaced, but `custom/` is yours.

Create custom agents from [[agent-template]]. They work exactly like bundled agents — `/agent`, `spawn`, scheduling, fuzzy matching — all supported.

Run `/emerge` to get agent suggestions based on your observed patterns.

---

## Adding a new bundled agent

1. Decide which bundle it belongs in (see bundle README.md files for scope)
2. Create the agent file from [[agent-template]] in that bundle subfolder
3. **Declare relevant skills** — if a registered skill (`skills/` → `~/.claude/skills` via `bash skills/setup.sh`) supplies methodology the prompt doesn't already encode, name it in the agent's `## Skills` section. Only where it genuinely adds — don't bolt generic skills onto a self-contained agent (it dilutes). Skills auto-load by description; naming them is a reliability nudge.
4. Add a row to the matching bundle table above
5. Test: `spawn {name} "test task"` → should resolve via glob match

If creating a new bundle (rare):
1. Create the bundle folder `agents/aios-{name}/`
2. Write `agents/aios-{name}/README.md` (one-paragraph scope + agent list)
3. Add a row to the **Bundles** table above
4. Update CLAUDE.md if the bundle changes spawn/matching logic
