# Switch keys in chat

With multi-key mode on and at least 2 keys that can use the current model, a **key button** appears next to the model button in the chat input bar.

## How to use it

- Tap the key button and choose a key.
- Choose **Automatic** to go back to the load balancing strategy.
- The button is highlighted while a key is chosen; hover it to see which one.
- In a narrow window the button moves into the "+" menu.

## Good to know

- The choice is **saved per provider**: every chat using that provider uses it, and it survives restarts. It is the same setting as "Preferred key" in Manage Keys.
- Only keys that can use the current model are listed (as recorded when you last fetched models).

## When the chosen key fails

As long as nothing has been output yet, **any error** (except you pressing stop) makes Nova move on to the other keys, and the reply arrives as usual.
