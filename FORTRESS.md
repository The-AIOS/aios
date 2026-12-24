# FORTRESS.md — Two-Machine AI Agent Architecture

> Setup manual for teammates running the AIOS across **two physical computers**: a primary MacBook (main / day-to-day driver) and a Mac mini (secondary / always-on agent host). This document is written for Claude sessions to read and execute the setup end-to-end. If you're a teammate and your Claude session is reading this for the first time, follow the section that matches the machine you're currently on.
>
> **New here? Read § The containment ladder first** — it places this document as the *top* rung and names the cheaper rungs most operators should do before buying anything.
>
> The architecture follows six defensive layers: network isolation, ecosystem lockdown, SSH hardening, permission gates, one-way data flow, and recovery mechanisms. Together they let a small operator run autonomous agents 24/7 without exposing credentials, networks, or sensitive systems.

---

## The containment ladder — find your rung before you buy hardware

**This document describes the top rung — rung 5 of 5.** It costs about $600 and a weekend, and most operators do not need it. But *containment* is not a thing you either have or lack — it is a ladder, and **you are already standing on it.** The rungs below are ordered by what they cost you, and each one is complete on its own: rung 2 is worth doing whether or not rung 4 ever happens.

The uncomfortable part, stated plainly: **most of the real risk reduction is rungs 1 and 2, and neither costs money.** A second machine contains the blast radius of an agent that misbehaves; it does nothing about a credential in a shell rc or a permission set that was never scoped. Buying the mini first is the satisfying move and the wrong order.

**Rung 0 — what you already have.** Nothing to do; this is the default install.
Your vault is a folder on your machine and a private repository you own. MCP tokens sit on your own disk. To cut a machine off, delete `~/.google_workspace_mcp/credentials/` **and** revoke the grant in your Google account's third-party access settings: deleting removes only the local copy, and a copied token keeps working until the grant is revoked. The framework has no telemetry of its own. Whether Claude Code runs your terminal commands in a sandbox depends on your setup, so check yours with `/sandbox` rather than assuming it. This is a real rung, not a placeholder.

**Rung 1 — know what leaves.** An hour, nothing to install.
Inventory your outbound paths and write the list down: which MCPs are connected and to whose servers · what your git remotes are and whether any is public · whether `hooks/pipeline/openrouter.py` has a key (it is inert without one — see [`MODEL-ROUTING.md`](./MODEL-ROUTING.md)) · what sits below the `AIOS-OPERATOR-IGNORES` marker in your `.gitignore`. **You cannot contain what you have not enumerated**, and this is the rung people skip because it produces no artifact.

**Rung 2 — scope what an agent can touch.** An afternoon, all software, no hardware.
Set permissions deliberately in `.claude/settings.json` rather than accepting whatever accumulated. Move every API key out of your shell rc into `~/.config/aios-secrets/*.env`, so a key is never in the environment of every process you launch. Install the git hooks (`bash hooks/install/install-git-hooks.sh`) so a credential cannot be committed by accident. Put private-data paths below the `.gitignore` operator marker, and true never-share entries in `.git/info/exclude`, which updates never touch. Commit through `aios-commit`, never `git add -A`. **This is the rung that pays.**

**Rung 3 — separate the risky work.** Software, per task.
Run experimental or untrusted work in its own git worktree so a bad edit cannot reach your main tree. For anything you would not want reading your keychain, a second macOS user account is a stronger boundary than any flag. Keep judgment work in sessions you can watch, and autonomous loops on machine-checkable changes only — the reasoning for that is in [`CLAUDE.md`](./CLAUDE.md) § Comprehension debt.

**Rung 4 — a cheap always-on box.** Roughly €5-10 a month, an afternoon.
The rung most people skip straight past, and usually the right one. A small VPS gives you the property that actually matters — *something that stays running when the laptop closes* — without $600 of hardware or a machine on your desk. Declare it rather than hand-configure it (a declarative OS config, or at minimum a scripted build you can re-run from zero), so the box is reproducible rather than a pet. It is not as contained as rung 5: it is somebody else's hypervisor, and it is on the public internet rather than behind your own firewall. For most operators those trades are fine, and an always-on agent that exists beats a perfectly-isolated one that does not.

**Rung 5 — the two-machine fortress.** ~$600 and a weekend. **The rest of this document.**
An always-on agent host on hardware you own, firewalled at the OS level, that can be compromised without reaching your primary machine, your network, or your identity. Worth it when agents genuinely run unattended around the clock, when the data may not sit on rented infrastructure, and when the blast radius of one going wrong is the thing you are managing.

> **Climb in order, and stop where the cost stops being worth it.** A single-laptop operator sitting deliberately on rung 2 is in better shape than one who bought a mini and left their keys exported in `~/.zshrc`. To find out where you actually are, ask a session: *"which containment rung am I on?"* — the probes are in the next section and any session can run them.
---

## The four properties of an unattended agent host

The containment rungs are a path, not a certificate. Use these four properties to decide whether a particular unattended setup is acceptable; each can be only partly true.

| Property | What AIOS already gives you | What still needs a decision or setup |
|---|---|---|
| **The agent loop is separated from the primary environment and from code execution.** | Rung 3 can use a worktree and a separate macOS user. Rung 4 moves the always-on worker to a VPS; rung 5 moves it to a second physical machine. Both keep the worker away from the main computer's files and identity. | Claude Code's sandbox and permission rules constrain tools on the same host; they do not put the model loop on a separate control plane. A VPS or second machine separates the worker from the main machine, not the loop from the code it runs. For a stronger boundary, use a dedicated unprivileged OS user and only the repositories and directories the job needs. |
| **Credentials stay out of where code runs.** | Rung 2 removes API keys from shell startup files and centralizes them in `~/.config/aios-secrets/*.env`; the git hook helps stop accidental commits. SECURITY.md explains why the identity reading untrusted content should differ from the identity holding credentials. | Moving a key to another readable file does not remove it from the agent's reach. `~/.claude.json`, OAuth caches such as `~/.google_workspace_mcp/credentials/`, and MCP tokens can still be readable by the same user. For unattended work, use a dedicated OS account or host, least-privilege tokens, and only the connectors the task needs; revoke unused grants. Do not put the primary operator's browser, Apple, Google, or GitHub identity on the worker merely because setup is easier. |
| **Network access is an allowlist.** | Claude Code's sandbox and permission controls can restrict what a session reaches. On rung 5, Layer 1's `pf` rules let nothing open a connection to the host except SSH and Screen Sharing, and block the host from reaching the LAN (except its DNS server and DHCP), the tailnet, broadcast, multicast and IPv6; a rung-4 VPS should have an equivalent host and cloud-firewall policy. | Past those blocks, Layer 1 lets the host reach any internet address on any port, so it is **not yet a destination allowlist**. If the requirement is that only named hosts and MCP endpoints are reachable, add explicit egress rules and test them from the worker. The rung-4 VPS setup and its reproducible build remain tracked in [#264](https://github.com/The-AIOS/aios/issues/264). |
| **Every session leaves a reviewable record.** | Claude Code continuously writes local JSONL transcripts under `~/.claude/projects/`; AIOS's installer sets `cleanupPeriodDays` to 3650 only when the operator has no value, while Claude Code's own default is 30 days. `/close-session` records the shift in the daily note, and commits preserve code changes. | Retention is not the same as review. Before a long unattended run, decide how long transcripts must be kept and how you will inspect them: use `/export` for a readable current transcript, archive JSONL at `SessionEnd` if you need structured retention, and review the next morning's `/today`, `/close-session` block, commits, and blocked items. Treat transcripts as sensitive: they can contain mail, file contents, tool output, and anything the session read. |

The framework has no server and no telemetry of its own. The AIOS App can send a weekly count if you turn it on; the [privacy policy](https://www.the-aios.com/privacy) lists what it sends. Claude Code is separate: it has model-provider traffic, and can have operational telemetry, feedback uploads and Remote Control syncing. Check Claude Code's current [data-usage and telemetry documentation](https://code.claude.com/docs/en/data-usage) and the [transcript retention settings](https://code.claude.com/docs/en/settings-reference#cleanupperioddays) for the account and configuration in use.

If you optionally enable Claude Code's [OpenTelemetry export](https://code.claude.com/docs/en/monitoring-usage), a collector listening on the same machine can keep metrics and logs on that host. It is not installed by AIOS, and prompt, response, tool-detail, and tool-content capture is gated separately and redacted by default. OpenTelemetry metrics alone are not a complete session transcript; keep the local transcript and daily-note record for the full shift. A localhost collector also does not make model inference local or prevent provider/Remote Control traffic.

**Minimum pre-flight:** know which OS user runs the worker, which credentials that user can read, which outbound destinations the firewall actually permits, and where the transcript and shift summary will be reviewed. If any answer is "unknown", treat the host as a supervised setup rather than an unattended one.

---

## Which rung am I on? — the probes

Read-only, and safe to run at any time. Ask a session *"which containment rung am I on?"* and it should run these and report the rung with its evidence. **Name the rung by what is true, not what is aspired to** — a rung-5 owner with an API key exported in a shell rc is on rung 1, because containment is the weakest link and not the most expensive component.

```bash
# ── rung 1 · what leaves ────────────────────────────────────────────────────
git -C ~/aios remote -v 2>/dev/null | awk '{print $2}' | sort -u        # any PUBLIC remote?
grep -c 'AIOS-OPERATOR-IGNORES' ~/aios/.gitignore 2>/dev/null           # operator marker?
test -f ~/aios/hooks/pipeline/openrouter.py \
  && python3 ~/aios/hooks/pipeline/openrouter.py --check 2>&1 | tail -2 \
  || echo "rail:not-installed (run /aios:update)"

# ── rung 2 · what an agent can touch ────────────────────────────────────────
test -f ~/aios/.claude/settings.json && echo "settings:present" || echo "settings:absent"
find ~/.config/aios-secrets -name '*.env' -maxdepth 1 2>/dev/null | wc -l
# the hooks dir git actually uses -- honours core.hooksPath, which the installer sets; a fixed
# .git/hooks/pre-commit path reported ABSENT on every correctly installed vault (#151)
( cd ~/aios && test -x "$(git rev-parse --git-path hooks)/pre-commit" ) && echo "githook:installed" || echo "githook:ABSENT"
grep -lE '^[[:space:]]*export[[:space:]]+[A-Z0-9_]*(API_KEY|TOKEN|SECRET)' \
  ~/.zshrc ~/.zshenv ~/.bashrc ~/.bash_profile 2>/dev/null   # empty output = good

# ── rung 3 · separation ─────────────────────────────────────────────────────
echo $(( $(git -C ~/aios worktree list 2>/dev/null | wc -l) - 1 ))      # ADDITIONAL worktrees

# ── rung 4/5 · always-on + isolation ────────────────────────────────────────
command -v tailscale >/dev/null 2>&1 && echo "tailscale:cli" \
  || { test -d /Applications/Tailscale.app && echo "tailscale:app (GUI install)" \
       || echo "tailscale:absent"; }
sudo -n pfctl -s rules 2>/dev/null | head -3 || echo "pf:not-readable (needs sudo)"
```

### Reading them — five of these lie if taken at face value

Every one of these was wrong on a live machine before it was fixed, and **each failed in the direction of a false reading**, which is what matters when the output is a safety claim.

- **`command -v tailscale` misses a GUI install.** The Mac app ships its binary inside the bundle and never puts it on `PATH`, so the naive probe reports *absent* on a machine that reaches its fortress over Tailscale daily. Check the app bundle too.
- **`pfctl` without sudo** prints nothing and exits non-zero. That is **not-readable**, never *no firewall*.
- **The rc-grep prints filenames only when it matches**, so **empty output is the good case**. An error is neither good nor bad.
- **`git worktree list` always prints the main tree**, so the useful number is one less than the line count. Reporting the raw `1` marks rung 3 satisfied for everybody.
- **`ls ~/.config/aios-secrets/*.env` is fatal under zsh** — an unmatched glob aborts the command *before* `ls` runs, so redirecting stderr does nothing and the probe dies on exactly the machine it exists to describe. Use `find`, which takes the pattern as an argument.

**When a probe cannot run, say so and exclude it from the verdict** rather than counting it either way. A rung claimed on the strength of a probe that never executed is worse than no verdict at all.

`/aios:housekeeping` runs this as **Bucket 28** on its normal cadence, so the check happens without anyone remembering to ask.


---

## Two-machine model — what runs where

| Machine | Role | Always-on? | What runs on it |
|---|---|---|---|
| **MacBook (main)** | Day-to-day driver. The human's primary computer. | No (closes the lid, travels) | Interactive Claude Code sessions, IDE, browser, primary identity |
| **Mac mini (secondary)** | Agent host. Sits on AC power, isolated by firewall. | Yes (24/7) | Remote-controlled Claude Code workers, overnight shifts, scheduled cron agents |

The mini is named in this doc as *the mini* or *the secondary machine*. The MacBook is *the main computer* or *the main*. Teammates may give their own machines pet names (e.g. naming the mini after a person, server, or theme) — those names live in each teammate's `USER.md → ## Identity` table, not in this shared infrastructure.

---

## Architecture overview

```
MacBook (main)
    ↓ SSH + git pull (management only)
    ↓ Tailscale mesh (recovery access from anywhere)
═════════════════════════════════════════════ Firewall boundary (pf)
Mac mini (secondary)
    ↓ git push to GitHub (results only)
    ↓ Outbound HTTPS/DNS only (no inbound from local network)
```

The mini sits on the same physical Wi-Fi as the main but is firewalled at the OS level, preventing lateral movement to other devices on the network.

---

## Hardware + cost

- **Mac mini** (any recent model, plugged into AC power, kept open): ~$600 one-time
- **MacBook** (already owned by the operator): existing kit
- **Claude Code subscription** (Max tier or API budget): ~$20/month base + usage
- **Tailscale** (free tier sufficient for personal use): $0/month
- **Electricity** (24/7 mini operation): ~$5/month
- **Total monthly running cost**: ~$25

---

## SETUP — sequence the layers in this order

The setup is split into six layers. Layers 1-3 are mini-only (the fortress walls). Layer 4 runs on both machines. Layers 5-6 are coordination between them.

### Layer 1 — Network isolation (mini only)

First give the main a fixed LAN address (a DHCP reservation in your router): the rules name it. On the main, set this network's Private Wi-Fi Address to Fixed or Off, or the reservation will not hold. Then write the rules to an anchor file of their own on the mini, `/etc/pf.anchors/aios-fortress`. Do not replace `/etc/pf.conf`: it holds Apple's own anchors, which the system uses.

```
# /etc/pf.anchors/aios-fortress
main = "192.168.x.x"   # the main machine's reserved LAN address
dns  = "192.168.x.1"   # the DNS server the mini uses, often the router (see below)
table <local_nets> const { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }

# The mini talking to itself, which local tools and servers do all the time.
pass quick on lo0 all no state
# The mini runs on IPv4 only: no IPv6 out (`return`, so a program that tries IPv6 first falls
# back at once), and the last rule below lets none in.
block return out quick inet6 all

# Out: DNS, DHCP and Tailscale's own DNS first. Then nothing else to the LAN, the tailnet,
# broadcast or multicast: no router admin page, no NAS share, no scan, no way into the main.
pass out quick proto { tcp, udp } to $dns port 53 keep state
pass out quick proto udp from any port 68 to any port 67 keep state
pass out quick proto { tcp, udp } to 100.100.100.100 port 53 keep state
block return out quick to { <local_nets>, 100.64.0.0/10, 224.0.0.0/4, 255.255.255.255 }
# Everything else is the internet.
pass out quick all keep state

# In: the main on the LAN, and your devices over Tailscale (Layer 6), reach SSH and Screen
# Sharing. (A client's source port is random: never match on it.) DHCP replies renew the lease.
pass in quick proto tcp from { $main, 100.64.0.0/10 } to any port { 22, 5900 } keep state
# Optional, off by default: only if you use Screen Sharing's High Performance mode (both Macs
# Apple silicon, macOS 14 or later). Apple says that mode needs UDP 5900-5902 between the two
# Macs. Apple does not say what happens when that UDP is blocked, and this line has not been
# tested end to end on a host running these rules. Uncomment it only if you need that mode.
# pass in quick proto udp from { $main, 100.64.0.0/10 } to any port 5900:5902 keep state
pass in quick proto udp from any port 67 to any port 68
# Nothing else may open a connection to the mini, from anywhere.
block in quick all
```

For `dns`, `scutil --dns | grep nameserver` on the mini lists the server it uses (read it before turning on Tailscale, which puts its own `100.100.100.100` first). Name every IPv4 address it lists (the mini runs on IPv4 only): `dns = "{ 192.168.1.1, 192.168.1.2 }"`.

The Screen Sharing rule covers the standard mode, which Apple lists as TCP 5900. Apple's guide to High Performance screen sharing says both Macs must reach each other over UDP 5900, 5901 and 5902, and its port list names UDP 5901-5902 for Screen Sharing's real-time streams ([High Performance screen sharing](https://support.apple.com/guide/remote-desktop/apdf8e09f5a9/mac), [TCP and UDP ports used by Apple software products](https://support.apple.com/103229)). The default rules let none of that in. If you use that mode, the commented line above is the one to try, and the check below is where you find out whether it works.

Load the anchor from `/etc/pf.conf` (once: the `grep` skips it if the lines are already there) and check it parses:

```bash
grep -q 'anchor "aios-fortress"' /etc/pf.conf || printf 'anchor "aios-fortress"\nload anchor "aios-fortress" from "/etc/pf.anchors/aios-fortress"\n' | sudo tee -a /etc/pf.conf
sudo pfctl -nf /etc/pf.conf        # parse only: fix any error before loading
```

Then turn pf on with a safety net. pf lets through only connections it sees start, so turning it on freezes every connection already open to or from the mini, the session you are typing in included, and so does any Screen Sharing session you have open to it (programs on the mini reconnect on their own). If you are setting the mini up over Screen Sharing, that window stops responding too: type the commands below over SSH, or expect to reconnect. Do it while no agent is working on the mini. That session cannot undo a mistake, so a timer does: it turns pf off again after 5 minutes unless you keep it. First, on its own, so that sudo never asks for a password inside the timer:

```bash
sudo -v
```

Then start the timer:

```bash
sudo nohup sh -c 'rm -f /var/run/aios-fortress-keep; pfctl -e -f /etc/pf.conf; sleep 300; [ -e /var/run/aios-fortress-keep ] || pfctl -d' >/dev/null 2>&1 &
```

Within those 5 minutes, open a new SSH session and a Screen Sharing session from the main (in High Performance mode, if that is the mode you use). If both work, keep pf on from the new session:

```bash
sudo pfctl -s info | grep -q 'Status: Enabled' && sudo touch /var/run/aios-fortress-keep && echo kept
sudo pfctl -a aios-fortress -sr    # the rules, as pf read them
```

If either fails, or the keep step prints nothing, wait: pf turns itself off and you can reconnect. Fix the rules, then start the timer again. Never turn pf on another way until the rules are kept: the LaunchDaemon below turns it on at once.

Once kept, keep pf on across reboots with a LaunchDaemon of your own. macOS loads `/etc/pf.conf` at boot (`com.apple.pfctl`, in `/System/Library/LaunchDaemons`) but never enables pf, so after a reboot the rules sit loaded and unused:

```bash
sudo tee /Library/LaunchDaemons/com.the-aios.fortress-pf.plist >/dev/null <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.the-aios.fortress-pf</string>
  <key>ProgramArguments</key><array><string>/sbin/pfctl</string><string>-e</string><string>-f</string><string>/etc/pf.conf</string></array>
  <key>RunAtLoad</key><true/>
</dict>
</plist>
PLIST
sudo launchctl bootstrap system /Library/LaunchDaemons/com.the-aios.fortress-pf.plist
```

After a reboot, `sudo pfctl -s info | head -1` reads `Status: Enabled` and `sudo pfctl -a aios-fortress -sr` lists the rules. A macOS update can restore Apple's `/etc/pf.conf` without the two anchor lines; the same check shows it.

**What this blocks:** the mini opening a connection to anything on the LAN or the tailnet (the router's admin page, a NAS share, a scan, the main itself), and sending broadcast or multicast, so an agent on the mini cannot reach internal services, wake machines or answer for another machine's `.local` name; and anything opening a connection to the mini, except SSH and Screen Sharing. The mini runs on IPv4 only. It still reaches the internet, its DNS server and Tailscale; between two machines on the same LAN, Tailscale goes through its relays or your public address instead of the LAN, and still connects. The mini no longer answers for `mini.local`: reach it by its IP address or its Tailscale name. **What it does not block:** your home's own public address. The mini reaches it like any internet address, many routers answer their admin page on it to machines inside, and a port you forward to a LAN machine is reachable through it; turn off the router's remote administration and any port forwards you do not need, then check from the mini that `curl -m 5 http://<your public IP>` fails. Nor ARP spoofing, which happens below pf, or a rogue DHCP server on the LAN, whose offers pf lets through like the router's; TLS and SSH host keys are what protect the mini's traffic from them. A virtual machine on macOS's shared network (192.168.64.x: UTM, Apple's `container`) loses its network unless you add rules for it. **What it keeps open:** SSH and Screen Sharing from the main on the LAN, and from your devices over Tailscale (Layer 6).

### Layer 2 — Apple ecosystem lockdown (mini only)

Disable automatic device discovery and cross-device sync on the mini:

```bash
# Disable Handoff / Continuity
defaults write ~/Library/Preferences/com.apple.handoff.display DisableAirTransfer -bool true

# Disable AirDrop
defaults write ~/Library/Preferences/com.apple.NetworkBrowser DisableAirDrop -bool true

# Disable Bonjour advertising
defaults write ~/Library/Preferences/com.apple.mDNSResponder.plist NoMulticastAdvertisements -bool true

# Disable Bluetooth (optional but recommended for headless mini)
sudo defaults write /Library/Preferences/com.apple.Bluetooth.plist ControllerPowerState -int 0

# Disable File Sharing (SMB). Leave Screen Sharing on: the main uses it, and Layer 1 lets only the main and your Tailscale devices in.
sudo launchctl unload -w /System/Library/LaunchDaemons/com.apple.smbd.plist
```

**Separate identity (important):**
- Create a distinct Apple ID on the mini (not the operator's primary Apple ID)
- Create a separate Google account for mini-specific services if the agents will use any
- Disable iCloud sync, Keychain sharing, Continuity, AirDrop
- Result: there are no credential paths from the mini back to the operator's primary accounts. If the mini is ever compromised, the blast radius stops there.

### Layer 3 — SSH hardening (mini only)

Generate a dedicated key pair **on the main machine**:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/agent_fortress -C "agent_access"
```

Turn on Remote Login on the mini (System Settings → General → Sharing → Remote Login). Then put these settings in a file of their own, `/etc/ssh/sshd_config.d/000-fortress.conf`, **on the mini**. macOS's `sshd_config` includes that folder at its top, and `sshd` keeps the first value it reads for each setting, so a file named to sort first wins over Apple's `100-macos.conf`. Check it with `sudo sshd -t` (silent when valid).

```
# No ListenAddress. On macOS, launchd owns port 22 on every interface and starts sshd per
# connection, so ListenAddress is ignored; on an sshd that honours it, 127.0.0.1 shuts the
# main out. Layer 1 decides who on the LAN may connect.

# Key-based auth only
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no

# Restrictions
PermitRootLogin no
AllowUsers <agent_user_account>
MaxAuthTries 3
LoginGraceTime 30s

# Disable forwarding/tunneling
AllowTcpForwarding no
AllowStreamLocalForwarding no
PermitTunnel no
X11Forwarding no
AllowAgentForwarding no

# Connection limits
ClientAliveInterval 300
ClientAliveCountMax 3
```

Authorize the public key (paste from the main's `~/.ssh/agent_fortress.pub`) into the mini's `~/.ssh/authorized_keys`:

```bash
mkdir -p ~/.ssh
chmod 700 ~/.ssh
echo "ssh-ed25519 AAAA... agent_access" >> ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
```

Nothing needs reloading: `sshd` starts per connection, so the next login reads the new settings. Keep the session you have open, and test from a second one on the main:

```bash
ssh -i ~/.ssh/agent_fortress <agent_username>@<mini_local_ip>
```

**If you reach the mini through Tailscale SSH instead.** Tailscale SSH (`tailscale up --ssh`, Layer 6) is a different server: Tailscale authenticates the connection with your tailnet identity and its access rules, not with `~/.ssh/authorized_keys` ([Tailscale SSH](https://tailscale.com/kb/1193/ssh)). On macOS only the open-source `tailscaled` can be a Tailscale SSH server, not the App Store or standalone app ([three ways to run Tailscale on macOS](https://tailscale.com/kb/1065/macos-variants)). If you skipped the key above, the settings in this layer leave macOS's own `sshd` with no way in, so Tailscale SSH is the only door.

**This layer's `sshd` settings do not guard that door.** `PermitRootLogin no`, `AllowUsers` and `authorized_keys` belong to macOS's own `sshd`. Tailscale authorizes a Tailscale SSH connection by the `ssh` rules in your tailnet policy file, and does not ask the client for further proof ([Tailscale SSH](https://tailscale.com/kb/1193/ssh)). So who may log in to the mini, and as which account, is decided there. A new tailnet starts with a rule that lets every member log in to their own devices as any non-root user or as `root`, and editing the `ssh` section replaces it. Replace it with a rule limited to the agent account, with the mini as its destination. For example, with the mini tagged `tag:mini`:

```json
"ssh": [
  {
    "action": "check",
    "src":    ["<your-tailnet-user>"],
    "dst":    ["tag:mini"],
    "users":  ["<agent_username>"]
  }
]
```

Put neither `root` nor `autogroup:nonroot` in `users`: with a tag as `dst`, `autogroup:nonroot` lets everyone in `src` log in as any non-root account on the mini. `check` makes you sign in again with your identity provider every so often (12 hours unless you set `checkPeriod`); `accept` does not. `users` must name an account that already exists on the mini: Tailscale does not create it. A tag must be defined in the policy's `tagOwners` before you use it, and the mini must carry it (on a mini already logged in, for example `sudo tailscale up --ssh --advertise-tags=tag:mini --force-reauth`). Tagging a device removes its user-based ownership ([tags](https://tailscale.com/kb/1068/tags)). Rule syntax: [policy file syntax](https://tailscale.com/kb/1337/policy-syntax).

With that rule in place, an `sshd` with no way in is an acceptable result. The key test above then fails, and that failure is expected. Test the door you actually use, from the main, by the mini's Tailscale name and without `-i`. This checks the account the rule allows:

```bash
ssh <agent_username>@<mini_tailscale_name>
```

Wherever this guide writes `ssh -i ~/.ssh/agent_fortress <agent_user>@mini` (Layer 6 and the session helpers), drop the `-i` option on such a mini.

### Layer 4 — Claude Code configuration (both machines)

#### Initial curated allowlist (week 1-2)

Create `~/.claude/settings.json` on both the main and the mini:

```json
{
  "permissions": {
    "allow": [
      "Bash(cd *, pwd, ls, mkdir, touch, cat, grep, find, ...)",
      "Read",
      "Edit",
      "Write",
      "WebFetch",
      "WebSearch",
      "Glob",
      "Grep"
    ],
    "deny": []
  }
}
```

#### Graduated permissions (week 3+)

After 1-2 weeks of observing what the operator actually does, expand to:

```json
{
  "permissions": {
    "allow": [
      "Bash(*)",
      "Read",
      "Edit",
      "Write",
      "WebFetch",
      "WebSearch",
      "Glob",
      "Grep",
      "mcp__*"
    ],
    "deny": [
      "Bash(rm -rf /)",
      "Bash(rm -rf /*)",
      "Bash(rm -rf ~)",
      "Bash(rm -rf ~/*)",
      "Bash(sudo rm -rf *)",
      "Bash(mkfs *)",
      "Bash(dd if=*)"
    ],
    "additionalDirectories": [
      "/Users/<user>/code",
      "/Users/<user>/vault"
    ]
  }
}
```

**Key principle:** keep the deny list short. Only block catastrophic commands. Routine operations are protected by the fortress walls (Layers 1-3) and by the agent's own intent layer (Layer 5+), not by per-command approval.

### Layer 5 — One-way data flow (both machines, coordinated)

Agents on the mini **commit results to GitHub**, never directly to the main's filesystem. The main **pulls those results** when ready to review.

**On the mini** — set up the agent's working repo:

```bash
cd ~/agent-results       # or ~/vault if syncing the AIOS vault
git init                 # or git clone <your-vault-or-results-repo>
git remote add origin <your-github-repo>
git config user.email "agent@fortress"
git config user.name "Agent"
```

The mini pushes its work after each shift.

**On the main** — pull results before starting your day:

```bash
cd ~/vault
git pull origin main
```

**Critical constraint:** the mini has no direct access to email, Slack, calendar, bank accounts, or production credentials on the main. Git pull/push through GitHub is the only sync channel. If the mini is compromised, the main is not.

### Layer 6 — Recovery mechanisms (both machines)

#### Tailscale mesh setup

Install on both machines:

```bash
brew install tailscale
sudo tailscale up
```

This gives the mini a stable hostname (e.g., `mini.tailnet-name.ts.net` or just `mini` via MagicDNS) reachable from anywhere on the internet. After this, SSH to the mini works from a coffee shop, an airport, or another country:

```bash
ssh -i ~/.ssh/agent_fortress <agent_user>@mini
```

If you turned on Tailscale SSH on the mini (`sudo tailscale up --ssh`), Tailscale authenticates this login instead of the key: see the end of Layer 3.

#### Bridge monitor (observability)

Create LaunchDaemon `/Library/LaunchDaemons/com.fortress.bridge-monitor.plist` on the mini to watch for session-bridge failures:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.fortress.bridge-monitor</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/local/bin/bridge-monitor.sh</string>
    </array>
    <key>StartInterval</key>
    <integer>3600</integer>
</dict>
</plist>
```

Create `/usr/local/bin/bridge-monitor.sh`:

```bash
#!/bin/bash
SESSION_FILE=~/.remote-control/session.json
VAULT=~/vault

if ! [ -f "$SESSION_FILE" ] || [ "$(jq -r '.status' "$SESSION_FILE")" != "connected" ]; then
    echo "$(date): Bridge down - code $(jq -r '.error_code' "$SESSION_FILE")" >> "$VAULT/logs/bridge-alerts.md"
    osascript -e 'display notification "Bridge disconnected" with title "Fortress Alert"'
fi
```

#### Session helpers (on the main)

Starting, messaging, reopening and closing sessions on the mini all go through the **agent bus** (next section): a request file written into the mini's `~/.aios/spawn-inbox/`, fulfilled by the AIOS surface running there. No helper here starts `claude` itself, and none injects keystrokes. One shell function writes a request over the SSH trust you already have:

```bash
# Write one bus request into the mini's inbox: spawn, send, kill or resume.
mini-bus() {
    local name=$1 json=$2
    printf '%s\n' "$json" | ssh -i ~/.ssh/agent_fortress <agent_user>@mini \
        "mkdir -p ~/.aios/spawn-inbox && cat > ~/.aios/spawn-inbox/$name.json"
}

# Examples
mini-bus research '{"name":"research","task":"<first prompt>"}'                  # spawn
mini-bus research-send '{"action":"send","name":"research","prompt":"<one line>"}'  # send
mini-bus research-kill '{"action":"kill","name":"research"}'                       # close it
mini-bus coordinator '{"action":"resume","name":"<coordinator_name>","prompt":"continue"}'  # reopen

# Open a screen share to the mini (works over Tailscale)
screen-mini() {
    open vnc://<agent_user>@mini
}
```

**A request only runs if a surface is alive on the mini.** The inbox folder outlives the App or the IDE, so a request written while none is running sits unclaimed and nothing reports it. Check `~/.aios/surfaces/*.json` on the mini names a running pid before relying on it. A `kill` closes the whole session (the respawn loop included), which a single-process kill does not.

---

## The agent bus — the one door through the wall

Everything above describes **walls**. This section describes the door, because the two machines are not useful to each other unless work can cross between them, and the way it crosses is the part that decides whether the walls still hold.

**Agents coordinate across machines by writing files, not by opening ports.** A JSON request dropped into `~/.aios/spawn-inbox/` on the far machine is picked up and fulfilled by whatever AIOS surface is running there. Four verbs, all of them just files:

- **`spawn`** — `{"name":"<kebab>","task":"<first prompt>"}` opens a named worker session there
- **`send`** — `{"action":"send","name":"<kebab>","prompt":"<one line>"}` delivers a prompt into a session already running
- **`kill`** — `{"action":"kill","name":"<kebab>"}` retires one
- **`resume`** — `{"action":"resume","name":"<kebab>","prompt":"<first prompt>"}` reopens a closed session with the context it earned

The far machine's own surface fulfils the request natively. No keystroke injection, no remote-execution helper, and **no listener**.

### Why this is fortress-compatible rather than a hole in it

**It is pull-based.** The receiving machine opens no port and runs no listener — it watches a directory it already owns. Layer 1 blocks every inbound connection except SSH and Screen Sharing from the main and your Tailscale devices, and this passes *through* that posture rather than against it, because nothing inbound is ever initiated. There is also no broker in the middle to fail or to compromise.

**The transport is a file, so the substrate is pluggable by construction** — `scp` over the existing SSH trust, a synced folder, a git repo, an object store, a Tailscale share. That is the same shape `/aios:collaborate` and `/aios:company` already use, and swapping the transport changes nothing about the protocol.

> ### ⚠️ The design invariant to protect
> **Zero inbound surface.** If a future design needs a listening port on the agent host, find another way. That single property is the reason this is compatible with everything above; trade it away and the six layers are defending a machine that now invites connections.

### Why a file bus rather than the built-in cross-session messaging

Claude Code ships native cross-session messaging that relays between your own sessions across machines. It is genuinely easier to set up, and for many people it is the right answer. The file bus is kept for four properties it does not have:

- **No cloud transit.** Relayed messages travel through a third party's servers and may be retained there while connected. The file bus is machine-to-machine over infrastructure you already control, which is the whole premise of this document.
- **No plan gate**, and it keeps working under configurations where the relay is unavailable.
- **Substrate-pluggable** — see above. The relay is one transport, permanently.
- **No inbound anything**, which is the invariant this document exists to protect.

Use the native relay when convenience wins and the content is unremarkable. Use the bus when the point is that nothing left your own metal.

### What is missing, stated plainly

**A request file carries no authentication and no requester identity.** It is an unauthenticated instruction to run an agent with arbitrary text. That is harmless when the only writer is you, across an SSH trust that already existed — and it becomes remote code execution the moment an inbox is shared with anyone else. **Do not share a spawn-inbox until requests are signed and the fulfiller verifies the signature before executing.** Treat the current bus as a single-operator convenience, not a multi-party protocol.

The protocol reference that cannot drift from the running code is written at startup by whichever surface boots: **`~/.aios/spawn-inbox/README.md`**. Read that for the details this section deliberately omits.

## Two machines, one operator

The walls above leave one direction open on the LAN: **the main reaches the host** (SSH, and the screen share `screen-mini` opens), and nothing else on the network reaches it. **Nothing is opened from the host back to the main**: that is a rule you keep (no SSH key, share or listener on the main for the host to use), and Layer 1's pf rules enforce it too: the host cannot open a connection to anything on the LAN or the tailnet, the main included. Four things follow when the same role runs on both machines, which in real use it often does: a front you work with on the laptop and its twin on the always-on host.

**1. Tell the two apart: `<name>@<machine>`.** Both copies of a role would otherwise commit under one git author and sign their messages with one name, and one machine's work would read as the other's. So a session's git author and committer, and the signature its bus messages open with, are `<name>@<machine>`: `site@main` and `site@mini`, `research@mini`. Until the wrappers set it from the machine's node id (#493), set it in the session's environment before it commits:

```bash
# in the session's shell, or the launch line that starts it; the email stays your own
export GIT_AUTHOR_NAME="research@mini" GIT_COMMITTER_NAME="research@mini"
```

and open each bus message with `From research@mini: …`.

**2. The bus runs one way.** `mini-bus` writes into the host's inbox over the SSH the main already has, so main → host works. A `send` written on the host resolves only against the host's own session registry (`~/.claude/sessions/`), so **a host session cannot reach a laptop session**, by design. When it has an answer for one, the answer goes where the request came from and the main will read it: the pull request review, the issue, the daily note; or to the operator. Opening SSH from the host back to the main is not the fix: it gives the main an inbound surface, the one thing § The agent bus says never to trade away.

**3. `@machine` is a label, not authentication.** It says which copy wrote a commit or a message; it proves nothing. The bus still carries no verified requester identity (§ What is missing, stated plainly), and a request signed `@main` written on the host is still just a file on the host.

**4. Reaching a test machine: a scoped key to one unprivileged account.** When a session on the main must run something on a test machine, give it its own key that logs into a single account with no admin rights and nothing of yours in it, never the operator's account or key. In that account's `~/.ssh/authorized_keys`, prefix the key with `restrict` (no forwarding, no agent, no X11) and, on a fixed LAN, `from="<main_local_ip>"`. Where the test runs one fixed thing, add `command="<that command>"` too, so the key can run nothing else: `restrict,from="<main_local_ip>",command="~/run-tests.sh" ssh-ed25519 AAAA…`.

## INSTRUCTIONS — Per machine

This section is split into "if you're a Claude session running on the main" vs "if you're a Claude session running on the mini." Read the one that matches `$CLAUDE_AGENT_NAME` semantics and the machine hostname.

### Instructions for MacBook (main) sessions

You're running on the operator's primary computer. Your role is interactive partnership — help the operator with the work in front of them.

**At session start (every session):** follow `CLAUDE.md` § Mandatory First Action and § Identity & Greeting: `~/aios/hooks/context/whoami` for your identity, then the context floor, then what the work points at.

**During the session, when the operator asks for a worker:**

- **On the mini** (a long overnight task, a deep research run): write a bus request into the mini's inbox, with `mini-bus` above or the same file over your own transport. The mini's surface opens the worker there; it commits its result to the vault.
- **On the main** (interactive, short-lived, needs the operator's screen): a request into the main's own `~/.aios/spawn-inbox/`, fulfilled by the App or Glass running here.

**At session end:** `/close-session` (or `/close-day`), then push the vault. The mini picks up your work in its next pull.

### Instructions for Mac mini (secondary) sessions

You're running on the agent host. Your role is to ship work autonomously, commit results, and report back via the vault.

**At session start (every session):**

1. Pull the latest vault: `cd ~/aios && git pull origin main`.
2. Follow `CLAUDE.md` § Mandatory First Action: `~/aios/hooks/context/whoami`, then the floor.
3. Your work arrives as the task of the bus request that opened you. If you were opened without one (a scheduled routine), read the latest daily note for what is queued.

**Identity discipline:** you are the mini's session, not the main's. Don't claim to be the operator's primary session.

**Who writes observed context.** A machine writes observed context when it actually worked with the operator, because only an interaction gives it something to observe. When the operator works with you here (over Remote Control, a screen share, or at the mini itself), your session captures what it observed like any session does, and **the `/close-day` that runs on this machine routes it, as the single writer for that ritual.** A shift with nobody present has no one to observe: record its results, not observations about the operator.

**During the shift:**

- Execute the task per `INTENT.md` autonomy levels
- Commit progress incrementally through `aios-commit`, then push
- If you hit a blocker that needs the operator's decision, write it to a `## Blocked` section in today's daily note and stop that item

**At shift end:** `/close-session`. Its block in the daily note is the record the main reads in the morning (`/today` picks it up). Push the vault.

### Handoff protocol — main ↔ mini coordination

**Work goes over the bus; the record lives in the daily note.** The main hands the mini a piece of work as a bus request (`spawn` with a task, or `send` to a session already running there), so each piece is addressed, tracked and either picked up or dead-lettered visibly. The mini's sessions record what happened in their `/close-session` blocks in the daily note, and the main's `/today` reads them the next morning: shipped items with their commit, drafts waiting for review, and anything under `## Blocked`.

Write each task with its own "done when", and say whether the mini may ship it or only draft it for review: the same distinction `INTENT.md` draws between autonomous and draft.

---

## OVERNIGHT SHIFTS

Overnight work is bus requests sent before you stop (each a `spawn` with its task) plus any scheduled routines you set up on the mini. Nothing on the mini invents work of its own: a queue derived from your notes would act on things you never handed over. To keep the mini idle for a while, send it nothing.

---

## PREVENT SYSTEM SLEEP (mini only)

Critical for 24/7 operation:

```bash
# Never sleep the system
sudo pmset -a sleep 0

# Keep disks awake
sudo pmset -a disksleep 0

# Display can sleep (saves energy, no impact on agents)
sudo pmset -a displaysleep 10

# Verify
pmset -g custom
```

Claude Code spawns `caffeinate -i -t 300` during active sessions, but `pmset` is the system-level policy that ensures the mini never sleeps when idle between tasks.

---

## TERMINAL VS IDE — run Claude Code in a terminal, not an IDE, on the mini

```bash
# SSH into mini
ssh -i ~/.ssh/agent_fortress <agent_user>@mini

# Launch the coordinator session
claude --remote-control --name <coordinator_name>
```

**Why Terminal, not VS Code?** Permission prompts in VS Code appear as IDE dialogs invisible to remote users. Terminal sessions route prompts through Remote Control, allowing approval from the operator's phone or laptop. For the main, either works — but for the mini, Terminal is mandatory.

---

## CHECKLIST — before going to production

### Executive verification
- [ ] Mini runs on isolated machine (not the operator's laptop)
- [ ] Mini cannot see other devices on the network (`ping 192.168.x.x` from mini fails)
- [ ] Mini asks permission before catastrophic commands (verify deny list)
- [ ] Plugin ecosystem is vetted (no open registries with untrusted code)
- [ ] Data flow is one-way (mini pushes results, main pulls — no shared filesystem)
- [ ] Blast radius understood if the mini is compromised (no credential paths back to the main)

### Technical implementation
- [ ] `pf` firewall rules block local network on the mini (persist across reboot via launchd)
- [ ] Ecosystem lockdown: Handoff, AirDrop, Bluetooth disabled on the mini
- [ ] SSH: key-only auth, specific IP, no forwarding, 3 auth attempts on the mini
- [ ] Claude Code: permission-gated with deny list for catastrophic commands on both
- [ ] Terminal sessions on the mini (not IDE)
- [ ] `pmset` prevents system sleep on the mini (`sleep 0`, `disksleep 0`)
- [ ] Tailscale mesh configured on both machines
- [ ] Bridge monitor LaunchDaemon running on the mini
- [ ] `mini-bus` and `screen-mini` in the main's `~/.zshrc`, and an AIOS surface (App or Glass) running on the mini to fulfil requests
- [ ] Intent framework document (`INTENT.md`) created and read at session start by both machines
- [ ] Pre-travel recovery test passed (spawn/kill/restart without issues)

---

## TROUBLESHOOTING

### "Bridge dropped, session unreachable"
- Check bridge monitor logs: `~/vault/logs/bridge-alerts.md` on the mini
- Use Tailscale fallback: `ssh -i ~/.ssh/agent_fortress <agent_user>@mini`
- Restart with `restart-mini`

### "Permission prompt invisible, session blocked"
- Ensure Claude Code runs in Terminal on the mini, not VS Code or other IDE
- Verify `--remote-control` flag is set
- Check Remote Control web interface is accessible from the main

### "Mini cannot see other network devices" (this is intended)
- Verify `pfctl -sr` shows rules are loaded
- Test with `ping 192.168.x.x` from mini (should fail = good)
- Test with `curl -m 5 http://192.168.x.1` from mini (the router's admin page: should fail = good)
- Test with `curl https://api.anthropic.com` from mini (should succeed = good)

### "The mini didn't pick up the work"
- On the mini, is a surface alive? `~/.aios/surfaces/*.json` must name a running pid. A request written while none runs sits unclaimed in `~/.aios/spawn-inbox/`, and nothing reports it.
- Is there a `<name>.json.undelivered` in the mini's inbox? That is a dead letter: its `_undelivered.reason` says why the work did not happen.
- `git log --all --oneline --since="2 days ago"` in the vault: what did the mini actually commit?

---

## RECOVERY — what to do if the mini is compromised

The architecture is built so compromise of the mini does NOT compromise the main. But if you detect an issue:

1. **From the main, SSH into the mini and stop all sessions:**
   ```bash
   ssh -i ~/.ssh/agent_fortress <agent_user>@mini "pkill -f 'claude'"
   ```
2. **Audit recent git activity:**
   ```bash
   cd ~/vault && git log --all --since="2 days ago" --author="Agent"
   ```
3. **Revoke the mini's GitHub deploy keys** (GitHub web UI → repo settings → deploy keys)
4. **Rotate the SSH key:**
   ```bash
   ssh-keygen -t ed25519 -f ~/.ssh/agent_fortress_new -C "agent_access"
   # Copy new public key to mini via console (not SSH)
   ```
5. **Re-image the mini from a clean macOS install** if compromise is suspected to be at the OS level.

The fortress design ensures step 5 is rarely needed — the firewall + identity separation contain most compromises to the mini itself.

---

## REFERENCES

- Security sources: CrowdStrike, Palo Alto Networks, Snyk Labs, MITRE ATLAS, Microsoft Security, Cisco, Trend Micro, Aikido Security, drduh macOS Security Guide
- Substack source (background reading): `chuycepeda.substack.com/p/the-fortress-how-to-run-ai-agents`
- Related infrastructure files in this repo:
  - [`README.md`](./README.md) — framework value-prop + philosophy (read first if FORTRESS landed you here cold)
  - [`SETUP.md`](./SETUP.md) — general AIOS setup (single-machine; complete this BEFORE extending to two machines)
  - [`START-HERE.md`](./START-HERE.md) — post-clone walkthrough for new operators
  - [`CLAUDE.md`](./CLAUDE.md) — behavioral contract for Claude every session
  - [`TOOLS.md`](./TOOLS.md) — full menu of commands/agents/skills/MCPs available across both machines
  - [`CHEATSHEET.md`](./CHEATSHEET.md) — day-to-day operating index
  - [`USER.md`](./USER.md) — per-machine identity + sources (each machine gets its own entry in `## Identity`)
  - [`INTENT.md`](./INTENT.md) — autonomy levels + decision boundaries (likely different per machine — the mini may run more autonomously than the main)
