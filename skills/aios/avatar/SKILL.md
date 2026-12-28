---
name: avatar
description: >-
  Give this computer's primary session a face: an animated portrait on a card in the AIOS App's sidebar that
  shows whether it is working, thinking, waiting, needs you, keeping watch over other sessions or resting.
  Use when the operator says "give my AIOS a face", "make my avatar", "I want to see you", clicks the App's
  "Give your AIOS a face", or asks to change a look, add another one, move the avatar to another computer,
  turn it off or remove it. Walks them through three short questions, makes the six pictures with the
  image tool or as a drawing, adds their blinks, checks them, and turns the card on with one approval. For the
  primary session only, never for workers. NOT for other sidebar cards (that is /aios:card and the boards
  skill) and NOT for a logo, a profile picture or a portrait of a real person.
---

# Avatar: a face for your primary session

The operator picks a character. From then on, a card in the App's sidebar shows it doing what the session is doing. They make three choices and one approval; everything else is yours. Speak their language and keep the machinery to yourself: they hear *"your card"* and *"the pictures"*, not hooks, frames or JSON.

One computer shows one face, its primary session's. The pictures live in the vault, in `vault/02 - assets/avatars/{name}/`, and `/aios:update` never touches them. Whether this computer shows them is kept on the computer.

**The tools.** Each one takes the session's name, the look's name and a mood, never a path, and says in words what is wrong:

```bash
uv run --offline --cache-dir "$HOME/aios/.aios-run/uv-cache" ~/aios/hooks/avatar/avatar-check.py …
#   the same way: avatar-locate.py, avatar-blink.py, avatar-retouch.py, avatar-draw.py
python3 ~/aios/hooks/avatar/avatar-board.py …      # preview, looks, look
python3 ~/aios/hooks/avatar/avatar-setup.py …      # on, off, packages, status
```

On Windows, run the last two with the interpreter SETUP §10's probe picks (often `python`). **When this session isn't allowed to run a line** (Claude Code refuses it, or their defenses are raised), don't look for another way. An `avatar-setup.py` line you give to them, with `! ` in front, to paste into this chat. Every other line, the `uv run` ones above all, runs only in your session, never in theirs: if yours can't, say so and stop there.

## 1. Before you ask anything

1. **Whose face:** this computer's primary session, from `USER.md` § Identity. `{name}` is its name. Several are listed, one per computer: it's you, if you are one of them. If you are another session, say so and offer to make it for the primary one. **None is named yet:** the card goes under that name, so ask what they'd like to call their primary session, add its row to that table on their yes, and say that the card moves with the session they open under that name. A name with anything but letters, digits and hyphens can't have a card: say it, and offer to rename the session first.
2. **Is there one already?** `avatar-setup.py status`, and look in the avatars folder. On → § 7. Off, with pictures in the vault → offer to use them here: *"You already have a face, from another computer. Shall I show it on this one too?"* A yes goes straight to § 6.
3. **Where they'll see it:** the card shows only in the AIOS App. If they use only Glass or a terminal, say that first and let them decide.
4. **The tools' packages:** `avatar-setup.py packages`, once. It downloads under 100 MB, so say so. If this session can't reach the internet, they run that line. Run it again if a tool says later that a package is missing.

## 2. Three questions

Ask them together, in plain words, and say that *"you choose"* is a fine answer to any of them:

1. *"Who should I be? An animal, a robot, a person who doesn't exist, a plant with opinions: anything original."*
2. *"What do I look like? A colour or two, and one detail that makes me easy to recognise."*
3. *"How do I talk? The card has a short line under the picture: 'on it', 'here when you're ready'. Dry, warm, funny?"*

**Not in this version:** a photo or a likeness of a real person, theirs included, and a character that belongs to someone else. Say it plainly and offer an original one with what they liked about it. Showing `examples/wren/` in this skill's folder helps when they want to see what they'll get. It's an example, never anyone's face.

Then write the **description**, the one text that keeps the character the same everywhere:

- Every visual fact in words: the shape of the head, the eyes, the colours, which side a detail is on. Colours are words (*warm coral*), never codes, and no text or brand names: a generator prints them into the picture.
- *Head and upper body, centred, the face in the middle.* The card is a small circle.
- It ends: *Plain very dark charcoal background. Original character. Absolutely no text, no letters, no numbers.*

## 3. The pictures

Six moods, in `vault/02 - assets/avatars/{name}/looks/{look}/`, square. `{look}` is a short name for this outfit (`day`, `garden`).

| Picture | What it shows |
|---|---|
| `waiting.png` | neutral and warm, looking at you, a slight smile. The one they see most |
| `working.png` | looking down at a glowing laptop at the bottom, its light on the face; a plain lid |
| `thinking.png` | eyes up to one side, a brow raised, a hand (wing, paw, antenna) at the chin |
| `resting.png` | eyes closed, head tilted, dim night light |
| `needs-you.png` | one hand raised in a friendly wave, looking straight at you, a little brighter |
| `orchestrating.png` | conducting: a slim white baton raised in one hand, the other open; nothing floating in the air |

Each mood is its own pose. A second pose for the same mood is never used: swapped hands on a still portrait look wrong.

### With the image tool (`nano-banana`)

**Say this and wait for a yes, before the first call:** *"I'll make about ten pictures with Google's image tool, at about 4 US cents each, on your own key. The description of your character, and the picture you pick, go to Google. Shall I?"* That price is for the tool's default model. If they chose another one, look up its price and say that instead; if you can't tell, say so.

1. **Four candidates** for `waiting`, from the description alone, saved with `output_path` in `vault/02 - assets/avatars/{name}/candidates/`. Show them and ask which one. Redo them if none fits, and say what each new round costs.
2. The one they pick becomes `looks/{look}/waiting.png`. Delete the other candidates.
3. **The other five from that picture,** never from the words alone: pass it in `reference_images`, with *"The same character as in the reference image: same face, same eyes, same head shape, same colours and details, same framing and size. Now {what it shows}."* and the closing sentences.
4. `avatar-check.py {name} {look} --sheet` puts them side by side, and says some are missing: that's expected here. Look at the sheet. Make again any picture whose face, colours or details drifted.

**A call that fails:** say so and offer the drawn version. Never send the description or a picture to another service. The key belongs to the connector: never read it, print it or ask for it here.

### Without it: draw

Don't push them to connect a tool. *"I can draw you myself. It's simpler, more like an illustration, and free."* Write one SVG per mood, plus one per blink (the same drawing with the eyes closed): `waiting.svg` and `blink.svg`, then `{mood}.svg` and `{mood}-blink.svg`; `resting` has no blink. Make one good drawing with named parts, and change only what the mood changes. Fill the frame: the card crops a circle from the centre.

`avatar-draw.py {name} {look}` turns them into pictures. A drawing may use only what is inside it, so no links to files or addresses. Look at every picture before you show it.

## 4. Blinks and small repairs

Drawn looks skip this: their blinks are drawn.

**Repairs first,** because a blink is a copy of its picture. Look at all four corners of each one at full size: stray letters land there. `avatar-retouch.py {name} {look} {mood} --box x0,y0,x1,y1` repairs only that spot.

**Then a blink for every mood except resting.** Never ask the image tool for closed eyes: it redraws the head, and the picture jumps.

1. `avatar-locate.py eyes {name} {look} {mood}` finds solid dark eyes and prints what the next tool needs. Eyes with whites: `avatar-locate.py grid {name} {look} {mood} --box …` gives you the face with coordinates on it, in the picture's own pixels. Read each eye's edges off the labels.
2. `avatar-blink.py {name} {look} {mood} --eye cx,cy,rx,ry --eye cx,cy,rx,ry`. Look at the check picture it names. An iris still showing: larger ellipses. The lid has the wrong colour: `--lid RRGGBB`, the head's own colour.

## 5. Finish and show

Write two small files:

- `looks/{look}/look.json`: `{"descriptor": "the description", "accent": "#RRGGBB"}`. The accent colours the ring and the effects. For a character with a glowing emblem on its chest, `"core": {"waiting": [x, y], …}` makes it breathe (`avatar-locate.py core` finds it).
- `avatar.json`, in `{name}/`: `{"title": "{Title}", "handle": "{name}", "look": "{look}", "lines": {"working": "…", "thinking": "…", "waiting": "…", "resting": "…", "needs-you": "…", "orchestrating": "…"}}`. The lines are theirs: their language, in the voice they chose, under 60 letters. If that isn't English, add `"since": "desde"` (that word in their language) for the time under the caption, which reads *since 22:48*.

`avatar-check.py {name} {look} --jpgs --sheet` makes the card's copies. **It isn't finished until this says `ok`.** Then `avatar-board.py preview {look} waiting --name {name}` writes a page that moves as the card will. Show them the sheet and that page, and ask if this is them. Change what they ask for.

## 6. Turn it on

One approval. Say what it does: *"Shall I put it in your sidebar? It adds four small entries to Claude Code's settings, so your card knows when I'm working, thinking or waiting. They run on this computer and send nothing anywhere, and your settings are saved first."*

On their yes: `avatar-setup.py on {name}`.

- **A card of that name that isn't an avatar** is never replaced. It says so: ask them what to do with it.
- Then: *"It's in your sidebar, and it moves with me from now on. To change it or take it away, tell me."* If the App isn't open, say they'll see it when they open it.

Commit the pictures with `aios-commit`, naming them.

## 7. Later

- **Another look:** say how big the change is before making it. A new outfit is a new look, with all six moods, from the same `waiting.png`. A new character starts at § 2. `avatar-board.py look {look}` switches.
- **"Show my other sessions too":** *"Their names will be on your card, and in any screenshot or shared screen. Do you still want that?"* The words about other sessions are in English for now; say so if they use another language. On a yes, `"fleet": true` in `avatar.json`. Then the card keeps watch while others work, and passes on that one of them needs you. `"fleet_drop": "acme-"` leaves out a prefix all of them share.
- **Another computer:** each one decides for itself. On that computer, § 1 finds the pictures already in the vault.
- **Remove it:** *"I'll take the card off your sidebar and undo the settings. Your pictures stay in the vault, unless you want them deleted too."* `avatar-setup.py off`, with `--delete-pictures` only if they said so. It stays off after updates.

**If it still says it needs them after they said yes:** that's expected. The card changes with the next thing you do, or when your turn ends, because nothing tells it about the yes itself.

**If the card doesn't move:** open a new session under that name first. Then `echo $CLAUDE_AGENT_NAME` must print `{name}`. The App checks its cards every 15 seconds, so a two-second mood rarely shows.
