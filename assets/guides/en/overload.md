# Overload & automatic key switch

When an error mentions **并发** (concurrency), **频繁** (too frequent), **429**, **limit** or **上游** (upstream), the relay is usually overloaded or rate limiting — your settings are fine.

## What happens

Nova asks:

1. **Retry now?** Yes regenerates the failed reply.
2. **You can try turning on auto-retry.** Skipped when auto-retry is already on.
3. **May Nova switch to another key automatically?** Only asked with multi-key mode on and another key to switch to.

Every prompt has **Don't remind me**. To see hidden prompts again, tap **Reset "don't show" choices** on this page.

## Permission to switch keys

- Not allowed: keys are switched only when the key itself is rejected (401, 403, 429, out of quota, …).
- Allowed: errors containing the words above (e.g. a 500 "upstream saturated") also move to another key.

You can revoke or grant this any time under **Settings → Guides → Prompts & permissions**. It is stored on this device only.
