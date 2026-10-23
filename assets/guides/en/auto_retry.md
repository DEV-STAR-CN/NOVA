# Auto-retry

Relays sometimes hit rate limits, too many concurrent requests or a busy upstream. With auto-retry on, a request that fails **before any output** waits a moment and tries again.

## Turn it on and tune it

**Settings → Preferences → Auto Retry** lets you change:

- **Max retries**: 3 by default.
- **Initial delay / backoff multiplier / max delay**: how long to wait between tries, growing each time.
- **Jitter**: randomize each wait by ±20% so many requests don't retry at once.
- **Retry on network errors**, **retry status codes**, **retry keywords**.
- **Stop keywords**: e.g. "balance", "quota", "invalid api key" — retrying would not help, so these are never retried.

## Together with multi-key mode

With multi-key mode on, the same key is retried first. When the retries run out and the error allows switching keys, the next key is tried.

A countdown is shown in the chat while waiting to retry.
