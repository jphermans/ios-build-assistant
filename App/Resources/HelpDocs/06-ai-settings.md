---
id: ai-settings
title: AI providers & keys
subtitle: Bring your own key, pick your model, and know exactly where requests go.
icon: key.horizontal
category: AI tools
order: 6
---

## Bring your own key

iOS Build Assistant doesn't ship an AI subscription or route your prompts through a middleman. You pick a provider, add your own API key, choose a model, and the app talks directly to that provider's endpoint.

**AI Settings** has two main cards:

- **AI provider & model** — choose a provider, optionally override the base URL, pick a model (or type a model ID) and paste an API key. A **Get a … API key** link sits beside the key field.
- **Saved provider & model choices** — every provider/model combination you save appears here with its endpoint and key status. Edit or remove a choice at any time.

Keys live only in the `tokens` table inside the protected SQLite settings database. The full key is never shown again; only the last four characters appear in summaries.

![AI Settings: fill in any provider and model, save the choice, and pick it for each prompt. There is no automatic routing.](help-ai-settings)

## Models and caching

Live model lists are fetched only when you press **Refresh Models**. Every successful list is cached in `settings.sqlite3`, keyed by provider and base URL, so opening AI Settings does not make network requests. The picker supports search, type filters, a **Free only** checkbox and FREE badges.

Only models that can answer a chat completion are listed for providers where the distinction matters (for example, NVIDIA NIM hides embedding and safety models). Custom endpoints are not filtered.

## Free tiers and paid tiers

Free providers are shown alongside paid ones; nothing is forced. When you select a free-tier model, the app checks that a key exists (unless the provider is keyless, like Kilo Gateway, OVH AI Endpoints or AI Horde). If the key is missing you get an immediate alert with a button to open the key page or AI Settings.

If a free tier runs out of credits or rate-limits mid-run, the app offers to retry on another saved tier that still has a token. If no alternative is saved, the original error is shown.

## Apple Foundation Models (local, optional)

**Apple Foundation Models (local)** is an optional keyless, on-device provider for simple edits and summaries. It uses the macOS 26+ FoundationModels framework and Apple Intelligence; no base URL or API key is sent anywhere and no network request is made. Select it like any other provider; its default model is `system`. If Apple Intelligence is unavailable on the Mac, selecting it returns a clear configuration message and cloud providers continue to work. Tool calling is not used by this local provider (it returns text completions only), so complex workspace-tool workflows should keep using a cloud/Codex provider.

## Codex CLI and ChatGPT sign-in

**Codex CLI (local)** uses an installed `codex` binary instead of an HTTP provider. If you are signed in to Codex on this Mac, no API key is needed. The optional key field sets `OPENAI_API_KEY` for that run.

The **ChatGPT subscription** card signs in with a ChatGPT Plus or Pro account using the device-code flow. Session and weekly usage bars come from the Codex usage endpoint, with a Refresh usage button and a Sign out button. OAuth tokens are stored in the SQLite database, not in `auth.json`.

![Codex / ChatGPT subscription sign-in and the saved provider & model choices list.](help-ai-saved)

## Where your prompts go

The app has no account, no analytics and no fallback provider. Creating with AI contacts the provider and base URL you selected and sends your prompt, app details and any attached reference image. Editing sends existing Swift sources; fixing sends compiler diagnostics and the referenced sources. Model listing and **Test Token** contact the same endpoint.

**Test Token** sends a tiny request and reports the provider and key suffix that answered, so you can confirm a key before using it on a real run.

## Timeouts and limits

Chat completions use a 180-second request timeout and a 300-second resource budget. Listing models and testing a token use shorter timeouts. NVIDIA NIM uses server-sent events streamed back to the app and assembled locally. If a provider times out or errors, the error is shown — the app does not quietly try another model.

## Key pages

The common providers all have direct links in **Where to get API tokens**, or press the **Get key ↗** link next to any row in **All Providers & API Keys**. That page lists every supported provider with a key field and a saved/not-saved indicator, so you can rotate keys without hunting through menus.
