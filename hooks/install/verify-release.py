#!/usr/bin/env python3
"""verify-release.py: pick the release an update may apply, and prove it was signed (#348).

Usage: verify-release.py <clone> <stored-hash>
  <clone>        the update's temp clone of canonical (a single-branch clone of the default branch)
  <stored-hash>  the hash this vault last applied (`.aios-update` hash=)

Prints one line and exits:
  0  verified<TAB><tag><TAB><commit>   apply exactly <commit>, detached
  3  current<TAB><tag>                 the newest signed release is what this vault already has
  3  none<TAB><why>                    nothing newer to apply (no release key yet, or no newer tag)
  2  refused<TAB><why>                 apply nothing; <why> says what failed

The rules (each one closes a way to get unsigned content applied):
  * The keyring is the one at <stored-hash> (.github/release-keys/allowed_signers), never the one in
    the release being checked: a release that also replaced the keyring would vouch for itself.
    A new key arrives in a release signed by a key the vault already trusts.
  * <stored-hash> must be a commit of the default branch (refs/remotes/origin/HEAD) before its
    keyring is trusted: the tracker is a vault file, and a fork's commit can be fetched by its id.
  * Only keyring lines carrying namespaces="git" count, so a key listed for another purpose cannot
    sign a release; valid-after/valid-before on a line are honoured for rotation (git checks them
    against the tag's own date). The lines are copied to a temporary signers file, so nothing in
    the operator's git config chooses the keyring.
  * A candidate is an annotated tag named v*, newest first by version, whose tag object names
    itself under the same ref (its `tag` line), whose commit is on the default branch and descends
    from <stored-hash>. The newest such tag must verify; if it does not, nothing is applied and
    no older tag is tried instead.
  * The tag carries exactly one signature, an SSH one, and only ssh-keygen is ever asked about it.
Stdlib only; never writes outside its temporary file.
"""
import os
import re
import subprocess
import sys
import tempfile

if sys.platform == "win32":
    # newline: update.md takes the commit from the end of this line, and a text stdout here would end it
    # with CRLF (#644).
    sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    sys.stderr.reconfigure(encoding="utf-8")

KEYRING = ".github/release-keys/allowed_signers"
# The first line of every kind of signature git reads in a tag: SSH, PGP (two spellings) and x509.
SIGNATURE = re.compile(r"^-----BEGIN .*(?:SIGNATURE|MESSAGE)-----", re.M)


def git(clone, *args, check=False):
    p = subprocess.run(["git", "-C", clone] + list(args), capture_output=True, text=True)
    if check and p.returncode != 0:
        raise RuntimeError((p.stderr or p.stdout).strip())
    return p


def is_ancestor(clone, a, b):
    return git(clone, "merge-base", "--is-ancestor", a, b).returncode == 0


def out(code, *fields):
    print("\t".join(fields))
    sys.exit(code)


def signers(text):
    """Keyring lines that may sign a release: not comments, limited to namespaces="git", and plain keys:
    a cert-authority line would accept any certificate that CA signs, so it is never a release key."""
    keep = []
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        if re.search(r'(?:^|[\s,])cert-authority(?:[\s,]|$)', s):
            continue
        m = re.search(r'(?:^|[\s,])namespaces="([^"]*)"', s)
        if not m or "git" not in [x.strip() for x in m.group(1).split(",")]:
            continue
        keep.append(s)
    return keep


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__.split("\n\n")[1])
    clone, stored = sys.argv[1], sys.argv[2]
    if not re.fullmatch(r"[0-9a-f]{40}", stored or ""):
        out(2, "refused", "the stored hash is not a full commit id (%s)" % stored[:12])
    main_ref = git(clone, "rev-parse", "--verify", "-q", "refs/remotes/origin/HEAD").stdout.strip()
    if not main_ref:
        out(2, "refused", "the clone has no default branch to check against")
    if not is_ancestor(clone, stored, main_ref):
        out(2, "refused", "the stored hash %s is not a commit of the default branch" % stored[:7])
    ring = git(clone, "show", "%s:%s" % (stored, KEYRING))
    keys = signers(ring.stdout) if ring.returncode == 0 else []
    if not keys:
        out(3, "none", "no release key at the version this vault has (%s)" % stored[:7])
    refs = git(clone, "for-each-ref", "--sort=-version:refname",
               "--format=%(refname:strip=2)%09%(objecttype)%09%(*objectname)", "refs/tags/v*").stdout
    cand = None
    for line in refs.splitlines():
        name, otype, commit = (line.split("\t") + ["", ""])[:3]
        if otype != "tag" or not commit:
            continue                                   # a lightweight tag is never a release
        if commit == stored:
            out(3, "current", name)
        if is_ancestor(clone, stored, commit) and is_ancestor(clone, commit, main_ref):
            cand = (name, commit)
            break                                      # the newest release ahead of this vault
    if not cand:
        out(3, "none", "no signed release newer than %s" % stored[:7])
    name, commit = cand
    body = git(clone, "cat-file", "tag", "refs/tags/" + name).stdout
    tagline = next((l[4:] for l in body.splitlines() if l.startswith("tag ")), "")
    if tagline != name:
        out(2, "refused", "tag %s names itself %s" % (name, tagline or "nothing"))
    blocks = SIGNATURE.findall(body)
    if blocks != ["-----BEGIN SSH SIGNATURE-----"]:
        out(2, "refused", "tag %s does not carry one SSH signature and nothing else (%d found)" % (name, len(blocks)))
    fd, path = tempfile.mkstemp(prefix="aios-signers-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write("\n".join(keys) + "\n")
        v = subprocess.run(["git", "-C", clone, "-c", "gpg.format=ssh", "-c", "gpg.ssh.program=ssh-keygen",
                            "-c", "gpg.ssh.allowedSignersFile=" + path, "-c", "gpg.ssh.revocationFile=",
                            "-c", "gpg.program=false", "-c", "gpg.openpgp.program=false",
                            "-c", "gpg.x509.program=false",
                            "verify-tag", "refs/tags/" + name], capture_output=True, text=True)
    finally:
        os.remove(path)
    if v.returncode != 0:
        why = (v.stderr.strip().splitlines() or ["no valid signature"])[-1]
        out(2, "refused", "tag %s does not verify with the release key this vault trusts: %s" % (name, why))
    out(0, "verified", name, commit)


if __name__ == "__main__":
    main()
