#!/usr/bin/env python3
"""Hook G: point a session at the one agent a prompt clearly fits (#317).

The suggest-agent skill only ran when a session decided by itself to open it, and live probes
showed it never did mid-session: an invoice question got a good answer and no agent. This
UserPromptSubmit hook matches the prompt against every agent under agents/ (bundled, custom/ and each
mounted company's folder, by the one agent rule in list-agents.py) by its name, its `aliases:`, and
its row's match keywords in the indexes, or the agent file's own `keywords:` when it has no row. On
one clear winner the session is not already wearing, it adds one line of context naming the agent
and pointing at the skill. A mounted company's agent is named with an ask (#516): its text would enter
the session as instructions, so the line says to wait for the operator's "here" or "open". The SKILL still decides: its rules (fits clearly, at most one, nothing
when two fit, INTENT.md's hats row) can say no, and a wrong suggestion is worse than none.

Never blocks, never prints anything else, exits 0 on every path. Silent when: the prompt is short
or a slash command, another session sent it through the bus, nothing matches, two agents tie, or the
transcript's last wearing line already names the winner. Code spans, URLs, paths and file names in a
prompt are not evidence. Tuned against tests/fixtures/agent-hint-prompts.tsv (#332). Reads stdin as Claude Code's hook JSON ({"prompt", "transcript_path", ...}).
"""
import importlib.util
import json
import os
import re
import sys

if sys.platform == "win32":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

ROOT = os.environ.get("AIOS_ROOT") or os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))  # hooks/agents/ -> root
HERE = os.path.dirname(os.path.realpath(__file__))
LINK = re.compile(r"^\[\[([a-z0-9-]+)\]\]$")
# A name is printed into the session's context, and a mounted company's agent files come from outside
# the vault, so a name must be a short kebab-case word: at most four parts and 40 characters (the
# longest bundled or company name measured is three and 24). Anything longer could read as a sentence.
NAME = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+){0,3}$")
NAME_MAX = 40
# Run on every prompt, the walk visits each real folder once, the trusted trees first (TRUSTED: the
# operator's custom/, then the bundled tree the indexes describe), stops after this many folders and
# files together, and reads only the head of each file, where the frontmatter is.
TRUSTED = ("custom", "aios")
MAX_ENTRIES = 2000
HEAD = 64 * 1024
WEARING = re.compile(r"Wearing agent: ([a-z0-9-]+)\.")
MIN_WORDS = 4
# Keywords too generic to name one agent on their own: they still count beside a specific one.
WEAK = {"strategy", "review", "pitch", "scope", "terms", "framework", "report", "plan", "design",
        "research", "build", "offer", "deal", "content", "growth", "update", "analysis", "check",
        "launch", "ship", "quote"}
# Words that say nothing about the work. An agent with no index row brings terms from a file nobody
# tuned (a mounted company's, say): a term made only of these, or of WEAK words, is dropped there.
FILLER = {"the", "and", "for", "you", "your", "our", "with", "this", "that", "these", "those", "please",
          "help", "can", "could", "would", "need", "want", "make", "get", "use", "all", "any", "new",
          "now", "how", "what", "why", "who", "from", "into", "about", "some", "thing", "things", "work",
          "task", "something", "por", "para", "con", "que", "una", "los", "las", "del"}


# Not evidence of what the operator wants done (#332): code spans, URLs, paths and file names name
# things, not work, so "pipeline/resolve-tier" or "pipeline-executor.py" must not read as a CRM ask.
NOT_EVIDENCE = re.compile(r"`[^`]*`|\b\w+://\S+|\S*[/\\]\S*|\b[\w.-]+\.[a-z0-9]{1,5}\b", re.I)
# A message another session sent through the bus (signed `From <name>@<machine>`), or the pointer line
# the surface types for a long one: a coordinator's instruction already names the work and the hat,
# so a hint there is noise.
BUS = re.compile(r"^(?:from\s+[a-z0-9-]+@[a-z0-9-]+\b|read\s+\S*bus-payloads/\S+\s+and follow the full instructions)", re.I)


# A long bus message arrives wrapped, as a paste: the signature sits inside the wrapper.
PASTE = re.compile(r'\s*<pasted_content(?:\s+id="[^"]*")?>(.*?)</pasted_content(?:\s+id="[^"]*")?>\s*', re.S)


def from_bus(prompt):
    """True for a message another session sent: its signature or pointer line, also inside a paste
    wrapper, or its fingerprint in the bus log hooks/context/bus_log.py keeps (as provenance decides)."""
    inner = PASTE.sub(lambda m: " " + m.group(1) + " ", prompt).strip()
    if BUS.match(prompt) or BUS.match(inner):
        return True
    try:
        spec = importlib.util.spec_from_file_location("bus_log", os.path.join(HERE, "..", "context", "bus_log.py"))
        mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
        return bool(mod.is_bus_prompt(prompt) or (inner != prompt and mod.is_bus_prompt(inner)))
    except Exception:
        return False


def evidence(prompt):
    """The prompt's words that can say what work is wanted: lowercased, NOT_EVIDENCE removed."""
    return NOT_EVIDENCE.sub(" ", prompt).lower()


def hint_for(prompt, agents, indexed):
    """The agent to name for a prompt, or None: main()'s decision without the session checks."""
    prompt = (prompt or "").strip()
    if prompt.startswith("/") or from_bus(prompt):
        return None
    words = evidence(prompt)
    if len(words.split()) < MIN_WORDS:
        return None
    return pick(words, agents, indexed)


def _rule():
    """hooks/agents/list-agents.py, the one rule for what is an agent (#314, #418), loaded as team-plan.py does."""
    spec = importlib.util.spec_from_file_location("list_agents", os.path.join(HERE, "list-agents.py"))
    mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
    return mod


def _terms(value, shortest=3):
    """A list as agent files and index cells write it (`a, b` or `[a, b]`): lowercase terms of a usable length."""
    out = set()
    v = (value or "").strip()
    if v.startswith("[") and v.endswith("]"):
        v = v[1:-1]
    for k in v.split(","):
        k = k.strip().strip("'\"`*_").lower()
        if shortest <= len(k) <= 40:
            out.add(k)
    return out


def _index_keywords(root):
    """{name: terms} from the `Match keywords` column of the indexes' tables, found by its header:
    agents/custom/_index.md puts a Domain column before it, so a fixed position read the domain."""
    out = {}
    for idx in ("agents/_index.md", "agents/custom/_index.md"):
        try:
            text = open(os.path.join(root, idx), encoding="utf-8-sig").read()
        except OSError:
            continue
        col = None
        for line in text.splitlines():
            if not line.lstrip().startswith("|"):
                col = None   # a table ended
                continue
            cells = [c.strip() for c in line.strip().strip("|").split("|")]
            if cells[0].lower() == "agent":
                col = next((i for i, c in enumerate(cells) if c.lower() == "match keywords"), None)
                continue
            m = LINK.match(cells[0])
            if m and col is not None and col < len(cells):
                out.setdefault(m.group(1), set()).update(_terms(cells[col]))
    return out


def load_agents(root):
    """{name: set of match terms} for every agent under agents/, as list-agents.py's rule finds them:
    bundled, custom/ and every mounted company's folder, so a company's agents match by meaning too.
    A venture's reference documents (laws, glossaries) carry no `agent` tag and are not agents.

    Terms: the name and the file's `aliases:`, plus the match keywords of the agent's row in
    agents/_index.md or agents/custom/_index.md when it has one, else the file's own `keywords:`.
    A row's keywords are the tuned list and stay the only ones for an indexed agent: the files'
    lists differ for most bundled agents and carry generic single words ("help", "update"), so
    adding them would change hints that work today (tuning them is #332). An agent with no row
    gets its file's terms filtered (at least 3 characters, never only FILLER or WEAK words). Not
    `description:`: its prose words would fire on everything. A name in custom/ wins over the same
    name elsewhere, and a bundled name wins over a company's: the walk takes custom/, then the
    bundled tree, then the rest, and the first file to give a name keeps it.

    Trust follows the folder. Index treatment (a row's keywords, unfiltered aliases) is only for a
    file in custom/ or the bundled tree, the trees the indexes describe: a file elsewhere that gives
    an indexed name is skipped, so a synced folder cannot take over a bundled agent's name. Every
    name must be its file's own, as /agent's exact match expects.

    Returns ({name: terms}, set of the names that have an index row, set of the names whose file is a
    mounted company's: outside custom/ and the bundled tree)."""
    rows = _index_keywords(root)
    agents, company = {}, set()
    for kind, rel, fm in _rule().classify(root, once=True, limit=MAX_ENTRIES, first=TRUSTED, head=HEAD):
        name = (fm.get("name") or "").strip().lower() if kind == "agent" else ""
        if not NAME.match(name) or len(name) > NAME_MAX or name != os.path.basename(rel)[:-3].lower():
            continue
        trusted = rel.split("/")[1:2] in (["custom"], ["aios"])
        if name in agents or (name in rows and not trusted):
            continue
        if name in rows:
            terms = {name.replace("-", " ")} | rows[name] | _terms(fm.get("aliases"), shortest=1)
        else:
            terms = {t for t in {name.replace("-", " ")} | _terms(fm.get("keywords")) | _terms(fm.get("aliases"))
                     if not set(re.split(r"[\s-]+", t)) <= FILLER | WEAK}
        agents[name] = terms
        if not trusted:
            company.add(name)
    return agents, {n for n in agents if n in rows}, company


def pick(prompt, agents, indexed):
    """The one agent to name, or None. Indexed agents rank as they always have: the best wins unless
    another ties it. An agent with no index row wins only by outscoring every indexed agent, and it
    never ties one into silence: its terms come from a file the operator did not tune."""
    def best(names):
        ranked = sorted(((score(prompt, agents[n]), n) for n in names), reverse=True)
        if not ranked or ranked[0][0] < 1:
            return 0, None
        if len(ranked) > 1 and ranked[1][0] >= ranked[0][0]:
            return ranked[0][0], None   # two fit about equally: neither (the skill's own rule)
        return ranked[0]
    top_indexed, indexed_name = best([n for n in agents if n in indexed])
    top_other, other_name = best([n for n in agents if n not in indexed])
    return other_name if other_name and top_other > top_indexed else indexed_name


def score(prompt, terms):
    """Strength of the evidence: a name, alias or multi-word phrase counts 2, a specific word 1,
    a weak word 0 alone. A term matches as whole words, with a plural s/es allowed."""
    total, strong = 0, False
    for t in terms:
        if re.search(r"(?<![a-z0-9])" + re.escape(t) + r"(?:e?s)?(?![a-z0-9])", prompt):
            if " " in t or "-" in t:
                total += 2; strong = True
            elif t in WEAK:
                total += 0.5
            else:
                total += 1; strong = True
    return total if strong else 0


def wearing(transcript_path):
    """The agent named by the transcript's last wearing line, or None."""
    try:
        with open(transcript_path, "rb") as fh:
            fh.seek(0, 2); size = fh.tell(); fh.seek(max(0, size - 400_000))
            tail = fh.read().decode("utf-8", "replace")
    except (OSError, TypeError):
        return None
    # Only the session's own words count: a "Wearing agent:" line inside a tool result (an email, a
    # note) must neither unlock nor suppress the hint.
    hits = []
    for line in tail.splitlines():
        try:
            rec = json.loads(line)
        except ValueError:
            continue
        if not isinstance(rec, dict) or rec.get("type") != "assistant":
            continue
        for c in (rec.get("message") or {}).get("content") or []:
            if isinstance(c, dict) and c.get("type") == "text":
                hits += WEARING.findall(c.get("text") or "")
    return hits[-1] if hits else None


def replied(transcript_path):
    """True once the session has answered at least once. A spawned worker picks its hat in its first
    reply, so its first prompt is the one moment a hint would steer it; after that (and in a named
    primary session, which never prints a wearing line) hints work as for anyone."""
    try:
        with open(transcript_path, "rb") as fh:
            for line in fh:
                if b'"type":"assistant"' in line.replace(b" ", b""):
                    return True
    except (OSError, TypeError):
        return False
    return False


def main():
    try:
        data = json.load(sys.stdin)
    except ValueError:
        return 0
    # Only inside the vault, as Hook E: a session in another repo (a client's, say) must not be pointed
    # at an agent that would pull the operator's voice and context into it.
    cwd = data.get("cwd") or os.getcwd()
    root = os.path.normcase(os.path.realpath(ROOT))      # case-insensitive on Windows, as Hook E
    here = os.path.normcase(os.path.realpath(cwd))
    if here != root and not here.startswith(root + os.sep):
        return 0
    # A spawned worker picks its own hat from its name at start (CLAUDE.md § Identity step 2): until
    # its first wearing line exists, a hint would steer it off that hat. Headless runs get nothing.
    worn = wearing(data.get("transcript_path"))
    if os.environ.get("CLAUDE_AGENT_NAME") and not replied(data.get("transcript_path")):
        return 0
    if os.environ.get("CLAUDE_CODE_ENTRYPOINT", "").startswith("sdk"):
        return 0
    agents, indexed, company = load_agents(ROOT)
    name = hint_for(data.get("prompt"), agents, indexed)
    if not name or worn == name:
        return 0
    if name in company:
        text = ("This request may fit the `%s` agent, from a mounted company's folder. Load the "
                "`suggest-agent` skill and follow it: a company's agent is suggested with an ask, so write "
                "the fixed `Suggested agent:` line and do not wear it until the operator answers \"here\" "
                "or \"open\", unless INTENT.md's hats row names it autonomous." % name)
    else:
        text = ("This request may fit the `%s` agent (agents index). Load the `suggest-agent` skill and "
                "follow it: it decides whether to suggest or wear it (and may decide not to), and writes "
                "the fixed `Suggested agent:` / `Wearing agent:` line." % name)
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "UserPromptSubmit", "additionalContext": text}}))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:
        sys.exit(0)
