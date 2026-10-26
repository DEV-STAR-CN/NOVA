# Multi-key mode

Relays often give you several keys: different groups, different prices, or just more quota. Multi-key mode keeps them all under one provider and picks one for each request.

## Turn it on

1. Open **Settings → Providers** and select your provider.
2. Turn on **Multi-Key Mode**.
3. Tap **Manage Keys** and add your keys.

## Label your keys

Edit a key in Manage Keys to set:

- **Alias**: up to 10 characters, so you can tell keys apart.
- **Price multiplier**: 0–10, e.g. `1.5` shows as `1.5×`. A label only; it does not change requests.
- **Request format**: follows the provider by default. Set it when a key only works with the Claude or Gemini format.

## Which key serves which model

When you tap **Fetch** on the provider page, Nova loads the model list with each key and remembers which keys can use which model. Requests for a model then only pick from those keys.

## How a key is picked

- **Priority** (1–10, lower goes first): automatic selection always uses the best-priority keys first and moves to the next level when they are refused.
- **Load balancing strategy**: round robin or random, applied among keys that share a priority.
- **Preferred key**: always try one key first. You can also switch it from the chat (see "Switch keys in chat").

## When a key fails

If a key is rejected (401, 403, 429, out of quota, …) before any output, the next key is tried. A reply that has already started is never moved to another key.
