# Verification discipline

How to avoid shipping confident wrongness.

These rules were derived from real failures, each one caught late and each one
expensive. They are not about knowing more. They are about closing the distance
between making a claim and finding out it was false.

The failure mode they address is **anchoring**: forming an explanation early, then
reading subsequent evidence as confirming it. Anchoring is invisible from the
inside — it feels like being right. Tests do not catch it, because the code
usually works; what is wrong is the *explanation* of why.

---

## 1. A claim about mechanism requires the test that would falsify it

Never state *why* something happens from plausibility alone. State the mechanism
together with the observation that would disprove it, and run that observation.

> **The failure.** A reverse proxy returned HTTP 421. The cause was asserted to be
> a `sniStrict: true` setting. The actual cause was a comparison of *which TLS
> option set* each side resolved to — a different mechanism with different fixes.
> The wrong story was repeated across three documents, one of them a bug report
> destined for a third party.

The falsifying test took one command: connect with an SNI that matches no route.
Under the claimed mechanism it must fail; it returned `302`.

---

## 2. When evidence contradicts something you already said, stop and reconcile

This is the rule that actually matters, and the one most often violated.

> **The failure.** The falsifying test above *had already been run*, several turns
> earlier. Its result was even summarised correctly at the time — "strict SNI is
> effectively not enforced here". The wrong claim was then repeated anyway.

Having the disconfirming evidence is not the same as acting on it. On a
contradiction: halt, say plainly which earlier statement was wrong, and only then
continue. A contradiction noticed and not resolved will be resolved by someone
else, later, at higher cost.

---

## 3. Read what the tool printed, not the shape you expected

> **The failure.** `openssl s_client` prints `Protocol : TLSv1` in its session
> summary *even when the handshake was rejected*. A check that grepped for that
> line concluded TLS 1.0 was accepted. The refusal was three lines away:
> `alert protocol version`.

Match on the token that means the outcome, not one that merely co-occurs with it.
When a result is surprising — an old protocol apparently enabled, a check
unexpectedly passing — that is the moment to re-read the raw output, not to
report the surprise.

---

## 4. Distinguish "it renders" from "it runs"

Validation stages differ in what they prove:

| Check | Proves |
|---|---|
| `docker compose config` | the file parses and interpolates |
| `docker compose up` | the container actually starts |
| a request against it | the behaviour is what you claimed |

> **The failure.** "Compose aborts when a secret file is missing" was written into
> user-facing docs. `compose config` only *warns*; the abort happens later at
> container create. Correct in spirit, wrong in specifics — and the specifics were
> what the reader needed.

---

## 5. Verify on the real path

> **The failure.** Nine routes were verified fixed by testing port `444`. The
> tunnel actually connects to port `443`. The fix held on both, but that was luck:
> the verification did not exercise the path in use.

Before declaring something verified, name the exact path the real traffic takes
and confirm the test used it.

---

## 6. Assume tool output is truncated until you have checked

> **The failure.** An API listing appeared to show routers missing their internal
> counterparts, prompting a real investigation into a non-existent bug. The
> endpoint paginates at 100; there were 145.

Any listing API, log tail, or search result may be truncated. Check the total
against what you received before reasoning about absence. **Absence of evidence in
a truncated list is not evidence of absence.**

---

## 7. A comment must never satisfy a check

> **The failure (twice in one hour).** A script counted configured slots with a
> pattern that also matched `# Add DOMAINNAME_9, etc.` in a comment — so a comment
> masked genuinely missing config. Then a comment beginning `# shellcheck …` was
> parsed as a lint *directive*, erroring out and silently disabling checks for the
> whole file.

Anchor patterns to real syntax (`^\s*-\s*KEY$`), not to a substring that appears
in prose. And know which words are magic at the start of a comment in your tools.

---

## 8. Read the entry points before extending unfamiliar code

> **The failure.** A configuration switch was designed, built, documented, and
> then deleted, because the installer already implemented exactly that behaviour
> forty lines into a file that was never opened.

Before adding a capability to code you did not write, read its entry point in
full. It is faster than the rework.

---

## 9. Prove backward compatibility by regenerating the old output

The strongest compatibility claim is a byte-level one:

```bash
# generate with the OLD code and the NEW code, then:
cmp old.out new.out && echo "identical — upgrade is a no-op"
```

"Should be unchanged" is an opinion. `cmp` is not.

---

## 10. Audit adversarially before anything goes outward

Anything leaving your machine — a bug report, a PR, a repo someone else will run —
gets an independent pass first, by a reader with **no stake in the existing
explanation**. Brief it to find defects, not to confirm the work, and give it the
specific claims to refute.

This is not redundancy. An author checking their own reasoning re-runs the
reasoning that produced the error. A fresh reader does not.

When reporting the result, separate **defects you introduced** from **defects that
were already there**. Blurring them either inflates the damage or hides it.

---

## 11. Linting is a floor, not a fix

Install and wire up the linters — see `hooks/lint-on-edit.sh`. They cost nothing
per run and catch a permanent class of error.

But be clear about what they do not catch. Of the defects behind these rules,
`shellcheck` would have caught **none**: not the wrong causal story, not the
misread output, not the truncation, not the duplicated effort. It did not even
flag a root-shell path interpolation in the same repo.

Automate the floor. Do not mistake it for the ceiling.
