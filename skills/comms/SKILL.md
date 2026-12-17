---
name: comms
description: Draft or review any message to another person or agent (email, Slack, reply, pushback, status update, brief for a subagent) by modelling the recipient and testing the draft on fresh agents. Use for "/comms", "draft a reply to X", "write a message to X", "review this message", "tighten this", or before sending any non-trivial message on the user's behalf.
---

Draft in the user's voice. Use only facts the user supplied or that are in the thread. If an essential fact is missing, do not fill the gap: ask one question, or list it under **Missing / to confirm**.

## 1. Model the recipient

Before drafting, answer four questions about the recipient:

- What do they already know?
- What do they need to know to act?
- What should they not know?
- What will they infer from what is said, and from what is left out?

Look the recipient up in the people directory, `/Users/shuisongluar/work/notes/NUS-Enterprise/Directory.md`: grep it for their name, nickname or email, and read their row (role, what they own, recent interactions). Treat it as background for crafting the message, not content for it. Roles are as observed in notes, so do not cite one unless the user confirms it. If they are not listed, or the matter is personal, rely on what the user told you and the thread.

## 2. Sort the information

Separate what helps you craft the message from what belongs in it. Private context, motives, constraints, and internal deliberations stay out by default. Include one only when the user says to, or when the recipient cannot act without it.

## 3. Draft

- Lead with the action taken or the ask, then the outcome or the deadline.
- A settled decision is stated as settled, with its exact scope. No hedging, no "still exploring".
- Attribute facts to their source only as far as the user supplied them. Keep "X advised Y" separate from "our conclusion is Z".
- Offer alternatives only if verified and genuinely available.
- Plain words, short paragraphs. No apologies or praise unless useful and factual.
- Rewrite out AI tells: staged openers, one-line closers, not-X-but-Y contrasts, forced triads, stock words.

## 4. Fresh-agent review loop

Optimise for clarity per character. Run this loop with the Agent tool.

1. Spawn a **new** agent each round. Never reuse one and never fork. It must have no prior context.
2. Give it only what the recipient would have: the draft, the thread if the recipient is in it, and the recipient's role. Do not include private context, the user's motives, or earlier drafts.
3. Ask it: restate every detail, implication, and action the message asks of the recipient; list anything unclear, missing, or that it had to guess; say what it infers that was not stated.
4. Compare its answer with the intent. Fix every gap or wrong inference in the draft.
5. Repeat with another fresh agent until a round needs no clarification and the restatement matches the intent.
6. Then compress: cut words, retest with a fresh agent each time, and stop when further cutting would lose clarity, completeness, or naturalness. Keep the last version that passed.

For a one-line message, skip the loop and say so.

## Output

1. The message, ready to send, in a code block.
2. **Missing / to confirm**, only if something essential is absent.

Do not report the loop's rounds unless the user asks. If a round exposed a fact only the user can supply, ask for it.
