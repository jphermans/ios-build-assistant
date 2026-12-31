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

**AI Settings** has these main cards:

- **AI provider & model** — choose a provider, optionally override the base URL, pick a model (or type a model ID) and paste an API key. A **Get a … API key** link sits beside the key field.
- **OpenAI-compatible providers** — add any OpenAI-compatible server or gateway with its own name, Base URL and API key, retrieve its model list and activate it with one click. See the dedicated section below.
- **Codex / ChatGPT subscription** — sign in with ChatGPT and read your Codex usage windows; usage refreshes automatically when AI Settings opens.
- **Saved provider & model choices** — every provider/model combination you save appears here with its endpoint and key status. Edit or remove a choice at any time. Choices whose endpoint runs on this Mac (localhost, 127.0.0.1, ::1 — an Ollama or LM Studio server, for example) show a blue **localhost** tag after the model name.

Keys live only in the `tokens` table inside the protected SQLite settings database. The full key is never shown again; only the last four characters appear in summaries.

![AI Settings: fill in any provider and model, save the choice, and pick it for each prompt. There is no automatic routing.](help-ai-settings)

## OpenAI-compatible providers (custom endpoints)

The **OpenAI-compatible providers** card in AI Settings manages any server that speaks the OpenAI `/models` and `/chat/completions` API — LM Studio, Ollama, vLLM, llama.cpp server, LiteLLM, an Azure-style proxy or a hosted gateway.

1. **Display name** — a label for your list, for example `LM Studio` or `LiteLLM`.
2. **Base URL** — the API root including its version prefix, for example `http://localhost:1234/v1` (LM Studio), `http://localhost:11434/v1` (Ollama) or `https://gateway.example.com/v1`. A trailing slash is removed automatically.
3. **API key (optional for local servers)** — paste the key for hosted gateways; local servers usually work with an empty field. Use the eye button to reveal what you typed, **Paste** to paste from the clipboard, or **Clear** to start over.
4. **Retrieve Models** — calls `GET {Base URL}/models` with `Authorization: Bearer <key>` when a key is present, shows the count, caches the list under this endpoint URL, and fills the **Model** picker. If you prefer, you can also type a model ID directly without retrieving models.
5. **Add Provider** — saves the endpoint name, Base URL and selected model. The name, URL and key status appear under **Saved OpenAI-compatible providers**; **Edit** loads an entry back into the form, **Delete** removes it together with its saved endpoint key, and **Use with AI** fills the AI Settings fields above, saves the choice, and adds it to **Saved provider & model choices** so it is available in every prompt picker.

Keys are stored per endpoint URL in the protected SQLite `tokens` table (`custom|<Base URL>` account). That means two compatible servers can use different keys even when they offer the same model IDs, and editing one provider never overwrites another provider's key. The provider list itself (`ai.openaiCompatibleProviders.v1`) contains only names, URLs and model IDs — never keys. Retrieved model lists follow the same SQLite cache as built-in providers, so reopening Settings is instant; press **Retrieve Models** again to refresh from the server.

You can still use the built-in **Custom (OpenAI-compatible)** entry in the Provider dropdown for quick one-off endpoints; it shares the same per-URL key lookup and keeps working alongside saved OpenAI-compatible providers.

## Codex usage refreshes on open

Opening **Settings → AI** (or pressing **AI Settings…** again while Settings is already on another tab) checks the Codex sign-in state and fetches fresh 5-hour session and weekly usage windows automatically. The cached bars show immediately while the live request is in flight, the **Refresh usage** button remains available, and a failed live refresh shows the error without erasing the last known values. No usage request is made when Codex is not signed in.

## Fallback model & provider chain

The **Fallback model & provider chain** card in AI Settings lets you choose an ordered list of saved provider/model choices to try when the selected primary model fails. Press **Add Fallback…** to pick a saved profile, use the arrows to order them, or **Clear Chain** to remove all fallbacks.

Fallback triggers only on retryable failures: request timeouts, rate limits, context overflow (including “context length”/“maximum context” API errors), provider server errors, authentication/API errors, network failures and invalid/empty responses. It never triggers for cancellation or an invalid/short prompt. When a switch happens, the AI output log shows a line like `Fallback model: switching from OpenRouter · model-a to LM Studio · model-b (fallback 1/2) — rate limit (HTTP 429).` The run stays on the working fallback for the remaining tool steps; your explicit prompt choice is not overwritten, and the last switch message also appears in the fallback card. The chain is stored as saved-profile IDs in SQLite (`ai.fallbackChain.v1`), never secrets.

## Models and caching

Live model lists are fetched only when you press **Refresh Models**. Every successful list is cached in `settings.sqlite3`, keyed by provider and base URL, so opening AI Settings does not make network requests. The picker supports search, type filters, a **Free only** checkbox and FREE badges; when the endpoint is on this Mac, every model is tagged **localhost** and the header reads “Models from … · localhost”.

## Local model servers (Ollama, LM Studio)

The **Compatible providers** chooser under the Provider dropdown lists LM Studio and Ollama with their standard endpoints — picking **LM Studio** fills in `http://localhost:1234/v1`, picking **Ollama** fills in `http://localhost:11434/v1`. Every choice is saved into the compatible-providers list, so it can be chosen here again (with its Base URL, default model and saved API key) and activated with **Use with AI**; any other OpenAI-compatible endpoint you save joins the list the same way, and more can be added under *OpenAI-compatible providers* (vLLM, LiteLLM, llama.cpp, hosted gateways).

**The app starts and stops the local server according to the need.** When a prompt, Test Connection or Refresh Models runs against a stopped LM Studio or Ollama server, iOS Build Assistant starts it itself — LM Studio through its `lms server start` CLI, Ollama through the Ollama app or `ollama serve` — and waits until it answers, so a stopped server never fails your work. In AI Settings, a **Start LM Studio / Start Ollama** button appears next to the not-running warning, and a **Stop LM Studio / Stop Ollama** button appears while the server runs: stopping it frees its memory for Xcode when you are done with local models, and the next prompt starts it again. Unknown local ports and remote providers are never started or stopped automatically.

When the selected endpoint runs on this Mac, AI Settings checks that the server is actually up and shows the state under the model field: **Local server running at … — ready to use**, or an orange warning to start Ollama or LM Studio first (the check re-runs when the endpoint or the chosen model changes; any HTTP response counts as running). Below it you get the settings that fit this Mac's memory, for example: *This Mac has 32 GB memory — comfortable with quantized (q4) models up to 14B; 32B fits when the Mac is otherwise idle. Set the context to 8k or less (Ollama: num_ctx; LM Studio: context length), run one request at a time (OLLAMA_NUM_PARALLEL=1), and close large apps such as Xcode while the model works.* The rule of thumb: a q4-quantized model needs roughly 0.6 GB per billion parameters plus context memory, and macOS/Xcode keep a share of the RAM.

Only models that can answer a chat completion are listed for providers where the distinction matters (for example, NVIDIA NIM hides embedding and safety models). Custom endpoints are not filtered.

## Free tiers and paid tiers

Free providers are shown alongside paid ones; nothing is forced. When you select a free-tier model, the app checks that a key exists (unless the provider is keyless, like Kilo Gateway, OVH AI Endpoints or AI Horde). If the key is missing you get an immediate alert with a button to open the key page or AI Settings.

If a free tier runs out of credits or rate-limits mid-run, the app offers to retry on another saved tier that still has a token. If no alternative is saved, the original error is shown.

## Apple Foundation Models (local, optional)

**Apple Foundation Models (local)** is an optional keyless, on-device provider for simple edits and summaries. It uses the macOS 26+ FoundationModels framework and Apple Intelligence; no base URL or API key is sent anywhere and no network request is made. Select it like any other provider; its default model is `system`. If Apple Intelligence is unavailable on the Mac, selecting it returns a clear configuration message and cloud providers continue to work. Tool calling is not used by this local provider (it returns text completions only), so complex workspace-tool workflows should keep using a cloud/Codex provider.

## Codex CLI and ChatGPT sign-in

**Codex CLI (local)** uses an installed `codex` binary instead of an HTTP provider. If you are signed in to Codex on this Mac, no API key is needed. The optional key field sets `OPENAI_API_KEY` for that run.

The **ChatGPT subscription** card signs in with a ChatGPT Plus or Pro account using the device-code flow. Session and weekly usage bars come from the Codex usage endpoint and refresh automatically whenever AI Settings opens, with a Refresh usage button and a Sign out button as well. OAuth tokens are stored in the SQLite database, not in `auth.json`.

![Codex / ChatGPT subscription sign-in and the saved provider & model choices list.](help-ai-saved)

## Where your prompts go

The app has no account, no analytics and no fallback provider. Creating with AI contacts the provider and base URL you selected and sends your prompt, app details and any attached reference image. Editing sends existing Swift sources; fixing sends compiler diagnostics and the referenced sources. Model listing and **Test Token** contact the same endpoint.

**Test Token** sends a tiny request and reports the provider and key suffix that answered, so you can confirm a key before using it on a real run.

## Timeouts and limits

Chat completions use a 180-second request timeout and a 300-second resource budget. Listing models and testing a token use shorter timeouts. NVIDIA NIM uses server-sent events streamed back to the app and assembled locally. If a provider times out or errors, the error is shown — the app does not quietly try another model.

## Key pages

The common providers all have direct links in **Where to get API tokens**, or press the **Get key ↗** link next to any row in **All Providers & API Keys**. That page lists every supported provider with a key field and a saved/not-saved indicator, so you can rotate keys without hunting through menus.
