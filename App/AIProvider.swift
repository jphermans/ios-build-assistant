import Foundation

enum AIAPIFormat {
    case openAI
    case anthropic
    case google
    case foundationModels
}

enum AIProviderKind: String, CaseIterable, Identifiable, Codable {
    case openAI = "OpenAI"
    case anthropic = "Anthropic"
    case google = "Google Gemini"
    case openRouter = "OpenRouter"
    case xAI = "xAI"
    case groq = "Groq"
    case nvidia = "NVIDIA NIM"
    case mistral = "Mistral AI"
    case deepSeek = "DeepSeek"
    case together = "Together AI"
    case cerebras = "Cerebras"
    case sambaNova = "SambaNova"
    case fireworks = "Fireworks AI"
    case nebius = "Nebius AI Studio"
    case moonshot = "Moonshot (Kimi)"
    case qwen = "Alibaba Qwen"
    case zhipuAI = "Zhipu AI (Z.ai)"
    case cloudflareWorkersAI = "Cloudflare Workers AI"
    case cohere = "Cohere"
    case huggingFace = "Hugging Face Inference"
    case siliconFlow = "SiliconFlow"
    case bai = "B.AI"
    case anyapi = "AnyAPI"
    case powerTokens = "PowerTokens"
    case cheapLLM = "cheapllm.shop"
    case tokenReply = "TokenReply"
    case radeonCloud = "AMD Radeon Cloud"
    case ollamaCloud = "Ollama Cloud"
    case kilo = "Kilo Gateway"
    case llm7 = "LLM7"
    case openCodeZen = "OpenCode Zen"
    case ovhAI = "OVH AI Endpoints"
    case agnesAI = "Agnes AI"
    case reka = "Reka"
    case routeway = "Routeway"
    case bazaarLink = "BazaarLink"
    case aiNative = "AINative Studio"
    case aionLabs = "Aion Labs"
    case requesty = "Requesty"
    case navyAI = "NavyAI"
    case naraRouter = "NaraRouter"
    case seaLion = "SEA-LION"
    case orcaRouter = "OrcaRouter"
    case unoRouter = "UnoRouter"
    case xKiro = "xKiro"
    case modelScope = "ModelScope"
    case qianfan = "Baidu Qianfan"
    case volcengine = "Volcengine Ark"
    case longcat = "LongCat"
    case xfyun = "iFlytek Spark"
    case llmKiwi = "LLM.kiwi"
    case silvrAI = "SilvR AI"
    case speka = "Speka"
    case kenari = "Kenari"
    case kiosAPI = "KiosAPI"
    case typhoon = "Typhoon"
    case plugsky = "Plugsky"
    case inferbase = "Inferbase"
    case simpleLLM = "SimpleLLM"
    case llmtr = "LLMTR"
    case gizmo = "Gizmo"
    case blockrun = "BlockRun"
    case nabh = "nabh.cloud"
    case zro = "Zro (MoonMath.ai)"
    case electronHub = "ElectronHub"
    case experientialLabs = "Experiential Labs"
    case router9 = "Router9"
    case septorLabs = "Septor Labs"
    case clod = "CLōD"
    case lucidity = "Lucidity Composite"
    case airforce = "Api.Airforce"
    case dreamPrompting = "DreamPrompting"
    case waterfall = "Waterfall"
    case logfare = "Logfare"
    case iteraCompute = "IteraCompute"
    case freeModel = "FreeModel"
    case freeInference = "FreeInference"
    case megaNova = "MegaNova"
    case voidAI = "VoidAI"
    case munitoAI = "Munito AI"
    case kado = "Kado"
    case moondream = "Moondream"
    case pollinations = "Pollinations"
    case aiHorde = "AI Horde"
    case nutrient = "Nutrient"
    case meldport = "Meldport"
    case onomeo = "onomeo"
    case apinex = "APINex"
    case beatAPI = "BeatAPI"
    case blazeAPI = "BlazeAPI"
    case codex = "Codex CLI (local)"
    case appleLocal = "Apple Foundation Models (local)"
    case custom = "Custom (OpenAI-compatible)"

    var id: String { rawValue }

    /// Extended OpenAI-compatible gateway providers (some keyless). They use
    /// the standard /models and /chat/completions surface.
    var isExtendedGateway: Bool {
        switch self {
        case .bai, .anyapi, .powerTokens, .cheapLLM, .tokenReply, .radeonCloud, .ollamaCloud, .kilo, .llm7, .openCodeZen, .ovhAI, .agnesAI, .reka, .routeway, .bazaarLink, .aiNative, .aionLabs, .requesty, .navyAI, .naraRouter, .seaLion, .orcaRouter, .unoRouter, .xKiro, .modelScope, .qianfan, .volcengine, .longcat, .xfyun, .llmKiwi, .silvrAI, .speka, .kenari, .kiosAPI, .typhoon, .plugsky, .inferbase, .simpleLLM, .llmtr, .gizmo, .blockrun, .nabh, .zro, .electronHub, .experientialLabs, .router9, .septorLabs, .clod, .lucidity, .airforce, .dreamPrompting, .waterfall, .logfare, .iteraCompute, .freeModel, .freeInference, .megaNova, .voidAI, .munitoAI, .kado, .moondream, .pollinations, .aiHorde, .nutrient, .meldport, .onomeo, .apinex, .beatAPI, .blazeAPI:
            return true
        default:
            return false
        }
    }

    /// Providers that work without an API key (keyless public tiers).
    var isKeylessProvider: Bool {
        switch self {
        case .kilo, .ovhAI, .aiHorde, .codex, .appleLocal:
            return true
        default:
            return false
        }
    }

    /// Extra headers some gateway providers require.
    var extraRequestHeaders: [String: String] {
        switch self {
        case .routeway:
            return ["User-Agent": "Mozilla/5.0 iOSBuildAssistant/1.0"]
        case .navyAI:
            return ["User-Agent": "iOSBuildAssistant/1.0"]
        case .meldport:
            return ["X-Meldport-Funding": "promo"]
        default:
            return [:]
        }
    }

    /// Anonymous key for keyless gateways that expect a placeholder bearer.
    var anonymousToken: String? {
        self == .aiHorde ? "0000000000" : nil
    }

    var apiFormat: AIAPIFormat {
        switch self {
        case .anthropic: return .anthropic
        case .google: return .google
        case .appleLocal: return .foundationModels
        default: return .openAI
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .google: return "https://generativelanguage.googleapis.com/v1beta"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .xAI: return "https://api.x.ai/v1"
        case .groq: return "https://api.groq.com/openai/v1"
        case .nvidia: return "https://integrate.api.nvidia.com/v1"
        case .mistral: return "https://api.mistral.ai/v1"
        case .deepSeek: return "https://api.deepseek.com"
        case .together: return "https://api.together.ai/v1"
        case .cerebras: return "https://api.cerebras.ai/v1"
        case .sambaNova: return "https://api.sambanova.ai/v1"
        case .fireworks: return "https://api.fireworks.ai/inference/v1"
        case .nebius: return "https://api.studio.nebius.ai/v1"
        case .moonshot: return "https://api.moonshot.ai/v1"
        case .qwen: return "https://dashscope-intl.aliyuncs.com/compatible-mode/v1"
        case .zhipuAI: return "https://z.ai"
        case .cloudflareWorkersAI: return "https://api.cloudflare.com/client/v4/accounts/{account_id}/ai/v1"
        case .cohere: return "https://api.cohere.ai/compatibility/v1"
        case .huggingFace: return "https://huggingface.co"
        case .siliconFlow: return "https://siliconflow.com"
        case .bai: return "https://api.b.ai/v1"
        case .anyapi: return "https://api.anyapi.ai/v1"
        case .powerTokens: return "https://api.powertokens.ai/v1"
        case .cheapLLM: return "https://cheapllm.shop/v1"
        case .tokenReply: return "https://api.tokenreply.com/v1"
        case .radeonCloud: return "https://developer.amd.com.cn/radeon/api/v1"
        case .ollamaCloud: return "https://ollama.com/v1"
        case .kilo: return "https://api.kilo.ai/api/gateway/v1"
        case .llm7: return "https://api.llm7.io/v1"
        case .openCodeZen: return "https://opencode.ai/zen/v1"
        case .ovhAI: return "https://oai.endpoints.kepler.ai.cloud.ovh.net/v1"
        case .agnesAI: return "https://apihub.agnes-ai.com/v1"
        case .reka: return "https://api.reka.ai/v1"
        case .routeway: return "https://api.routeway.ai/v1"
        case .bazaarLink: return "https://bazaarlink.ai/api/v1"
        case .aiNative: return "https://api.ainative.studio/api/v1"
        case .aionLabs: return "https://api.aionlabs.ai/v1"
        case .requesty: return "https://router.requesty.ai/v1"
        case .navyAI: return "https://api.navy/v1"
        case .naraRouter: return "https://router.bynara.id/v1"
        case .seaLion: return "https://api.sea-lion.ai/v1"
        case .orcaRouter: return "https://api.orcarouter.ai/v1"
        case .unoRouter: return "https://api.unorouter.com/v1"
        case .xKiro: return "https://api.xkiro.com/v1"
        case .modelScope: return "https://api-inference.modelscope.cn/v1"
        case .qianfan: return "https://qianfan.baidubce.com/v2"
        case .volcengine: return "https://ark.cn-beijing.volces.com/api/v3"
        case .longcat: return "https://api.longcat.chat/openai/v1"
        case .xfyun: return "https://spark-api-open.xf-yun.com/v1"
        case .llmKiwi: return "https://api.llm.kiwi/v1"
        case .silvrAI: return "https://api.silvrai.net/v1"
        case .speka: return "https://speka.me/v1"
        case .kenari: return "https://kenari.id/v1"
        case .kiosAPI: return "https://api.kiosapi.id/v1"
        case .typhoon: return "https://api.opentyphoon.ai/v1"
        case .plugsky: return "https://plugsky.com/v1"
        case .inferbase: return "https://api.inferbase.ai/v1"
        case .simpleLLM: return "https://api.simplellm.eu/v1"
        case .llmtr: return "https://llmtr.com/v1"
        case .gizmo: return "https://api.gizmoplatforms.com/api/v1"
        case .blockrun: return "https://api.blockrun.ai/v1"
        case .nabh: return "https://api.nabh.cloud/v1"
        case .zro: return "https://zro.moonmath.ai/v1"
        case .electronHub: return "https://api.electronhub.ai/v1"
        case .experientialLabs: return "https://api.experientiallabs.ai/v1"
        case .router9: return "https://api.router9.com/v1"
        case .septorLabs: return "https://api.septorlabs.com/v1"
        case .clod: return "https://api.clod.io/v1"
        case .lucidity: return "https://composite.lucidity.sh/v1"
        case .airforce: return "https://api.airforce/v1"
        case .dreamPrompting: return "https://dreamprompting.com/api/v1"
        case .waterfall: return "https://api.getwaterfall.org/v1"
        case .logfare: return "https://logfare.ai/v1"
        case .iteraCompute: return "https://api.iteracompute.com/v1"
        case .freeModel: return "https://freemodel.in/v1"
        case .freeInference: return "https://freeinference.org/v1"
        case .megaNova: return "https://api.meganova.ai/v1"
        case .voidAI: return "https://api.voidai.app/v1"
        case .munitoAI: return "https://api.munito.ai/inference/v1"
        case .kado: return "https://api.kado.so/v1"
        case .moondream: return "https://api.moondream.ai/v1"
        case .pollinations: return "https://gen.pollinations.ai/v1"
        case .aiHorde: return "https://oai.aihorde.net/v1"
        case .nutrient: return "https://api.nutrient.io/ai/v1"
        case .meldport: return "https://api.meldport.com/v1"
        case .onomeo: return "https://onomeo.com/v1"
        case .apinex: return "https://api.apinex.bond/v1"
        case .beatAPI: return "https://api.beatapi.io/v1"
        case .blazeAPI: return "https://api.blazeapi.org/paid/v1"
        case .codex: return "codex-cli://local"
        case .appleLocal: return ""
        case .custom: return "http://localhost:11434/v1"
        }
    }

    var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4o-mini"
        case .anthropic: return "claude-sonnet-4-20250514"
        case .google: return "gemini-2.5-flash"
        case .openRouter: return "openai/gpt-4o-mini"
        case .xAI: return "grok-3-mini"
        case .groq: return "llama-3.3-70b-versatile"
        case .nvidia, .mistral, .deepSeek, .together, .cerebras, .sambaNova, .fireworks, .nebius, .moonshot, .qwen,
             .zhipuAI, .cloudflareWorkersAI, .cohere, .huggingFace, .siliconFlow:
            return ""
        case .codex: return ""
        case .appleLocal: return "system"
        case .custom: return ""
        default: return ""
        }
    }

    var requiresKey: Bool { self != .custom && !isKeylessProvider }

    /// Providers whose public API catalog is a free developer tier even though
    /// its /models response does not publish per-model pricing/free flags.
    /// NVIDIA NIM's integrate.api.nvidia.com catalog is free/rate-limited, so its
    /// listed models are labelled free in model lists.
    var catalogModelsAreFree: Bool { self == .nvidia }

    /// Providers that publish or offer a free tier; used only for labelling
    /// (FREE badges) and grouping in the provider list — never for routing.
    var supportsFreeTierFallback: Bool {
        if isExtendedGateway { return true }
        switch self {
        case .openRouter, .google, .groq, .cerebras, .mistral, .nvidia, .sambaNova, .nebius, .qwen,
             .zhipuAI, .cloudflareWorkersAI, .cohere, .huggingFace, .siliconFlow:
            return true
        default:
            return false
        }
    }

    /// The literal placeholder the user must replace in the Cloudflare base URL.
    static let cloudflareAccountPlaceholder = "{account_id}"

    /// True when the model can be called through the provider's
    /// /chat/completions endpoint. NVIDIA NIM's /models catalog also lists
    /// decision, embedding and safety models that only expose /v1/decisions,
    /// /v1/systemone or embedding endpoints; calling chat/completions for them
    /// returns a plain-text HTTP 404 "404 page not found".
    func modelSupportsChatEndpoint(_ modelID: String) -> Bool {
        let lower = modelID.lowercased()
        switch self {
        case .nvidia:
            let nonChatMarkers = [
                "decision", "systemone", "embed", "clip", "detector", "gliner",
                "guard", "safety", "calibration", "translate", "riva-",
            ]
            return !nonChatMarkers.contains(where: { lower.contains($0) })
        default:
            return true
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .anthropic: return "sk-ant-…"
        case .google: return "AIza…"
        case .nvidia: return "nvapi-…"
        case .zhipuAI: return "API key (id.secret)"
        case .cloudflareWorkersAI: return "Cloudflare API token"
        case .cohere: return "Cohere API key"
        case .huggingFace: return "hf_…"
        case .siliconFlow: return "sk-…"
        case .codex: return "Optional — uses Codex CLI login"
        case .appleLocal: return "Not required — on-device model"
        case .custom: return "Optional for local servers"
        case .kilo, .ovhAI: return "Optional — keyless free tier"
        case .aiHorde: return "Optional — anonymous key used when empty"
        default: return "sk-…"
        }
    }

    /// Official page where the user can create/copy this provider's API key.
    var apiKeyURL: URL? {
        switch self {
        case .openAI: return URL(string: "https://platform.openai.com/api-keys")
        case .anthropic: return URL(string: "https://console.anthropic.com/settings/keys")
        case .google: return URL(string: "https://aistudio.google.com/app/apikey")
        case .openRouter: return URL(string: "https://openrouter.ai/keys")
        case .xAI: return URL(string: "https://console.x.ai/")
        case .groq: return URL(string: "https://console.groq.com/keys")
        case .nvidia: return URL(string: "https://build.nvidia.com/")
        case .mistral: return URL(string: "https://console.mistral.ai/api-keys/")
        case .deepSeek: return URL(string: "https://platform.deepseek.com/api_keys")
        case .together: return URL(string: "https://api.together.ai/settings/api-keys")
        case .cerebras: return URL(string: "https://cloud.cerebras.ai/")
        case .sambaNova: return URL(string: "https://cloud.sambanova.ai/apis/")
        case .fireworks: return URL(string: "https://fireworks.ai/account/api-keys")
        case .nebius: return URL(string: "https://studio.nebius.ai/")
        case .moonshot: return URL(string: "https://platform.moonshot.ai/console/api-keys")
        case .qwen: return URL(string: "https://bailian.console.aliyun.com/?apiKey=1")
        case .zhipuAI: return URL(string: "https://open.bigmodel.cn/usercenter/apikeys")
        case .cloudflareWorkersAI: return URL(string: "https://dash.cloudflare.com/profile/api-tokens")
        case .cohere: return URL(string: "https://dashboard.cohere.com/api-keys")
        case .huggingFace: return URL(string: "https://huggingface.co/settings/tokens")
        case .siliconFlow: return URL(string: "https://cloud.siliconflow.cn/account/ak")
        case .bai: return URL(string: "https://b.ai/")
        case .anyapi: return URL(string: "https://anyapi.ai/")
        case .powerTokens: return URL(string: "https://powertokens.ai/")
        case .cheapLLM: return URL(string: "https://cheapllm.shop/")
        case .tokenReply: return URL(string: "https://www.tokenreply.com/")
        case .radeonCloud: return URL(string: "https://developer.amd.com.cn/radeon/")
        case .ollamaCloud: return URL(string: "https://ollama.com/settings/keys")
        case .kilo: return URL(string: "https://app.kilo.ai/")
        case .llm7: return URL(string: "https://token.llm7.io/")
        case .openCodeZen: return URL(string: "https://opencode.ai/auth")
        case .ovhAI: return URL(string: "https://www.ovhcloud.com/en/public-cloud/ai-endpoints/")
        case .agnesAI: return URL(string: "https://apihub.agnes-ai.com/")
        case .reka: return URL(string: "https://platform.reka.ai/")
        case .routeway: return URL(string: "https://app.routeway.ai/")
        case .bazaarLink: return URL(string: "https://bazaarlink.ai/")
        case .aiNative: return URL(string: "https://studio.ainative.studio/")
        case .aionLabs: return URL(string: "https://platform.aionlabs.ai/")
        case .requesty: return URL(string: "https://app.requesty.ai/")
        case .navyAI: return URL(string: "https://platform.navy.ai/")
        case .naraRouter: return URL(string: "https://router.bynara.id/")
        case .seaLion: return URL(string: "https://sea-lion.ai/")
        case .orcaRouter: return URL(string: "https://www.orcarouter.ai/")
        case .unoRouter: return URL(string: "https://unorouter.com/")
        case .xKiro: return URL(string: "https://xkiro.com/")
        case .modelScope: return URL(string: "https://modelscope.cn/my/myaccesstoken")
        case .qianfan: return URL(string: "https://console.bce.baidu.com/qianfan/ais/console/apiKey")
        case .volcengine: return URL(string: "https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey")
        case .longcat: return URL(string: "https://longcat.chat/platform/api_keys")
        case .xfyun: return URL(string: "https://console.xfyun.cn/services/cbm")
        case .llmKiwi: return URL(string: "https://llm.kiwi/")
        case .silvrAI: return URL(string: "https://platform.silvrai.net/")
        case .speka: return URL(string: "https://speka.me/")
        case .kenari: return URL(string: "https://kenari.id/")
        case .kiosAPI: return URL(string: "https://kiosapi.id/")
        case .typhoon: return URL(string: "https://playground.opentyphoon.ai/")
        case .plugsky: return URL(string: "https://plugsky.com/")
        case .inferbase: return URL(string: "https://platform.inferbase.ai/")
        case .simpleLLM: return URL(string: "https://simplellm.eu/")
        case .llmtr: return URL(string: "https://llmtr.com/")
        case .gizmo: return URL(string: "https://gizmoplatforms.com/")
        case .blockrun: return URL(string: "https://blockrun.ai/")
        case .nabh: return URL(string: "https://nabh.cloud/")
        case .zro: return URL(string: "https://zro.moonmath.ai/api-keys")
        case .electronHub: return URL(string: "https://datahub.electronhub.ai/")
        case .experientialLabs: return URL(string: "https://platform.experientiallabs.ai/")
        case .router9: return URL(string: "https://router9.com/")
        case .septorLabs: return URL(string: "https://septorlabs.com/")
        case .clod: return URL(string: "https://clod.io/")
        case .lucidity: return URL(string: "https://lucidity.sh/")
        case .airforce: return URL(string: "https://api.airforce/")
        case .dreamPrompting: return URL(string: "https://dreamprompting.com/")
        case .waterfall: return URL(string: "https://www.getwaterfall.org/")
        case .logfare: return URL(string: "https://logfare.ai/")
        case .iteraCompute: return URL(string: "https://iteracompute.com/")
        case .freeModel: return URL(string: "https://freemodel.in/")
        case .freeInference: return URL(string: "https://freeinference.org/")
        case .megaNova: return URL(string: "https://meganova.ai/")
        case .voidAI: return URL(string: "https://voidai.app/")
        case .munitoAI: return URL(string: "https://munito.ai/")
        case .kado: return URL(string: "https://kado.so/")
        case .moondream: return URL(string: "https://console.moondream.ai/")
        case .pollinations: return URL(string: "https://enter.pollinations.ai/")
        case .aiHorde: return URL(string: "https://aihorde.net/register")
        case .nutrient: return URL(string: "https://dashboard.nutrient.io/")
        case .meldport: return URL(string: "https://meldport.com/")
        case .onomeo: return URL(string: "https://onomeo.com/")
        case .apinex: return URL(string: "https://apinex.bond/")
        case .beatAPI: return URL(string: "https://beatapi.io/")
        case .blazeAPI: return URL(string: "https://blazeapi.org/")
        case .codex: return URL(string: "https://platform.openai.com/api-keys")
        case .appleLocal: return nil
        case .custom: return nil
        }
    }

    var baseURLHint: String {
        switch self {
        case .anthropic: return "Anthropic Messages API base URL."
        case .google: return "Gemini API base URL."
        case .nvidia: return "NVIDIA NIM OpenAI-compatible API (integrate.api.nvidia.com/v1)."
        case .deepSeek: return "DeepSeek OpenAI-compatible API; models are listed at /models."
        case .together: return "Together AI OpenAI-compatible API."
        case .cerebras: return "Cerebras OpenAI-compatible API."
        case .sambaNova: return "SambaNova OpenAI-compatible API."
        case .fireworks: return "Fireworks AI OpenAI-compatible API."
        case .nebius: return "Nebius AI Studio OpenAI-compatible API."
        case .moonshot: return "Moonshot (Kimi) OpenAI-compatible API."
        case .qwen: return "Alibaba Cloud DashScope international compatible-mode base URL."
        case .zhipuAI: return "Zhipu AI (Z.ai) OpenAI-compatible API: /chat/completions and /models (free $0 Flash models such as glm-4.7-flash and glm-4.5-flash)."
        case .cloudflareWorkersAI: return "Cloudflare Workers AI OpenAI-compatible API. Replace {account_id} in the base URL with your Cloudflare account ID (10,000 Neurons/day free tier)."
        case .cohere: return "Cohere compatibility API: /chat/completions and /models (trial tier free)."
        case .huggingFace: return "Hugging Face Inference OpenAI-compatible API: /chat/completions and /models (free inference tier when available)."
        case .siliconFlow: return "SiliconFlow OpenAI-compatible API: /chat/completions and /models ($0 open-weight free models)."
        case .codex: return "Local Codex CLI backend — no base URL is used."
        case .appleLocal: return "On-device Apple Foundation Models (Apple Intelligence) — no base URL or API key is used."
        case .custom: return "Any OpenAI-compatible /chat/completions endpoint; key is optional."
        default: return "OpenAI-compatible base URL, usually ending in /v1."
        }
    }
}

struct AISettings: Codable, Equatable {
    var provider: AIProviderKind = .openAI
    var baseURL: String = AIProviderKind.openAI.defaultBaseURL
    var model: String = AIProviderKind.openAI.defaultModel

    static let `default` = AISettings()

    var trimmedBaseURL: String { baseURL.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedModel: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }

    func validationError(token: String) -> String? {
        if provider == .appleLocal {
            return nil
        }
        if provider == .codex {
            if CodexOAuth.isConnected() { return nil }
            let status = CodexCLI.status()
            guard status.installed else {
                return "Not signed in with ChatGPT and Codex CLI is not installed. Sign in with ChatGPT in AI Settings → Codex CLI (local), install Codex CLI (`npm install -g @openai/codex`), or choose another provider."
            }
            let savedKey = token.trimmingCharacters(in: .whitespacesAndNewlines)
            if !status.ready && savedKey.isEmpty {
                return "Codex CLI is installed but not signed in. Sign in with ChatGPT in AI Settings, run `codex login` in Terminal, or enter an OpenAI API key below and press Save."
            }
            return nil
        }
        if trimmedModel.isEmpty {
            return provider == .custom ? "Enter a model ID for your endpoint." : "Enter a model ID."
        }
        if provider == .cloudflareWorkersAI && trimmedBaseURL.contains(AIProviderKind.cloudflareAccountPlaceholder) {
            return "Replace {account_id} in the Cloudflare Workers AI base URL with your Cloudflare account ID."
        }
        guard let url = URL(string: trimmedBaseURL),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host(), !host.isEmpty else {
            return "Enter a valid http(s) base URL."
        }
        if provider.requiresKey && token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Enter an API key for \(provider.rawValue)."
        }
        return nil
    }
}

enum AISettingsStore {
    private static let storageKey = "ai.provider.settings.v1"

    static func load() -> AISettings {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let settings = try? JSONDecoder().decode(AISettings.self, from: data) else {
            return .default
        }
        return settings
    }

    static func save(_ settings: AISettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        SettingsDatabase.set(data, forKey: storageKey)
    }

    static func apiKey(for settings: AISettings) -> String {
        AITokenStore.token(provider: settings.provider, baseURL: settings.trimmedBaseURL)
    }
}

/// Provider keys live in the SQLite tokens table; the legacy ai-tokens.json
/// file is imported and removed once verified.
enum AITokenStore {
    private static let folderName = "iOS Build Assistant"
    private static let fileName = "ai-tokens.json"

    /// Legacy protected JSON token file (migrated into SQLite and removed).
    static var legacyFileURL: URL {
        if let override = ProcessInfo.processInfo.environment["IOSBA_TOKEN_FILE_PATH"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        // Command-line unit tests must never read, rewrite or delete the user's
        // real protected token file: isolate them in a throwaway temp file.
        if Bundle.main.bundleIdentifier == nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("iosba-tokens-tests-\(ProcessInfo.processInfo.processIdentifier).json")
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(folderName, isDirectory: true).appendingPathComponent(fileName, isDirectory: false)
    }

    static func read(account: String) -> String? {
        loadAll()[account]
    }

    /// Account names whose stored token is non-empty. Reads the protected token
    /// file (never returns token values) so provider selection can choose the
    /// next provider that actually has a usable saved token.
    static func accountsWithTokens() -> Set<String> {
        let tokens = loadAll()
        var accounts = Set<String>()
        for (account, value) in tokens where !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            accounts.insert(account)
        }
        return accounts
    }

    static func hasToken(account: String) -> Bool {
        accountsWithTokens().contains(account)
    }

    /// OpenAI-compatible endpoints each keep their own key keyed by base URL;
    /// built-in providers keep using their provider name as the account.
    static func customAccount(forBaseURL baseURL: String) -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.isEmpty ? AIProviderKind.custom.defaultBaseURL : (trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed)
        return "custom|" + normalized
    }

    static func account(provider: AIProviderKind, baseURL: String) -> String {
        provider == .custom ? customAccount(forBaseURL: baseURL) : provider.rawValue
    }

    /// Resolves the key for a provider at a specific endpoint. Custom
    /// endpoints prefer their per-URL key and fall back to the legacy Custom
    /// key entered in All Providers & API Keys.
    static func token(provider: AIProviderKind, baseURL: String) -> String {
        let primary = (read(account: account(provider: provider, baseURL: baseURL)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !primary.isEmpty { return primary }
        if provider == .custom {
            return (read(account: provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    @discardableResult
    static func saveToken(_ key: String, provider: AIProviderKind, baseURL: String) -> Bool {
        save(key, account: account(provider: provider, baseURL: baseURL))
    }

    static func deleteToken(provider: AIProviderKind, baseURL: String) {
        delete(account: account(provider: provider, baseURL: baseURL))
    }

    @discardableResult
    static func save(_ key: String, account: String) -> Bool {
        var tokens = loadAll()
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            tokens.removeValue(forKey: account)
        } else {
            tokens[account] = value
        }
        return saveAll(tokens)
    }

    static func delete(account: String) {
        var tokens = loadAll()
        if tokens.removeValue(forKey: account) != nil {
            _ = saveAll(tokens)
        }
    }

    static func fingerprint(_ key: String) -> String? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.suffix(4))
    }

    /// Reads provider keys from the SQLite tokens table. If a legacy protected
    /// ai-tokens.json file still exists, its keys are imported into SQLite,
    /// verified, and only then is the legacy file removed — no setting files
    /// remain in Application Support.
    private static func loadAll() -> [String: String] {
        migrateLegacyFileIfNeeded()
        return SettingsDatabase.allTokens()
    }

    private static func migrateLegacyFileIfNeeded() {
        let fileURL = legacyFileURL
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }
        guard let data = try? Data(contentsOf: fileURL),
              let fileTokens = try? JSONDecoder().decode([String: String].self, from: data) else {
            return
        }
        var tokens = SettingsDatabase.allTokens()
        for (account, value) in fileTokens {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !account.isEmpty, !trimmed.isEmpty else { continue }
            if tokens[account] == nil {
                tokens[account] = trimmed
            }
        }
        guard SettingsDatabase.replaceTokens(tokens) else { return }
        let stored = SettingsDatabase.allTokens()
        let verified = fileTokens.allSatisfy { account, value in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || stored[account] != nil
        }
        if verified {
            try? fm.removeItem(at: fileURL)
        }
    }

    private static func saveAll(_ tokens: [String: String]) -> Bool {
        SettingsDatabase.replaceTokens(tokens)
    }
}

enum AgentRole: String {
    case system
    case user
    case assistant
    case tool
}

/// Provider-neutral tool-calling types used by the Phase 1 workspace tools.
struct AgentToolCall: Codable, Equatable {
    let id: String
    let name: String
    let arguments: String
}

struct AgentToolSpec {
    let name: String
    let description: String
    let parameters: [String: Any]

    var openAISchema: [String: Any] {
        [
            "type": "function",
            "function": [
                "name": name,
                "description": description,
                "parameters": parameters,
            ],
        ]
    }
}

struct AgentToolCompletion {
    let text: String
    let toolCalls: [AgentToolCall]
}

struct AgentImage: Equatable {
    let mimeType: String
    let base64: String
    let pixelWidth: Int?
    let pixelHeight: Int?

    init(mimeType: String, base64: String, pixelWidth: Int? = nil, pixelHeight: Int? = nil) {
        self.mimeType = mimeType
        self.base64 = base64
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

struct AgentMessage {
    let role: AgentRole
    let content: String
    let images: [AgentImage]
    let toolCalls: [AgentToolCall]
    let toolCallID: String?
    let toolName: String?

    init(
        role: AgentRole,
        content: String,
        images: [AgentImage] = [],
        toolCalls: [AgentToolCall] = [],
        toolCallID: String? = nil,
        toolName: String? = nil
    ) {
        self.role = role
        self.content = content
        self.images = images
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.toolName = toolName
    }
}

struct ProviderHTTPError: Error, LocalizedError, Equatable {
    let status: Int
    let message: String
    /// Parsed Retry-After header or delay stated in the error body.
    let retryAfter: Date?
    /// Parsed X-RateLimit-Reset header (OpenRouter sends milliseconds since epoch).
    let rateLimitReset: Date?
    let hasRateLimitHeaders: Bool
    let errorType: String?
    let providerCode: String?
    let bodyText: String

    var errorDescription: String? { message }
}

struct RequestTimeoutInfo: Equatable {
    let provider: String
    let model: String
    let seconds: TimeInterval
}

enum AgentError: LocalizedError {
    case configuration(String)
    case http(String)
    case providerHTTP(ProviderHTTPError)
    case timeout(RequestTimeoutInfo)
    case invalidPrompt(String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .configuration(let message), .http(let message), .invalidPrompt(let message), .invalidResponse(let message):
            return message
        case .providerHTTP(let failure):
            return failure.message
        case .timeout(let info):
            return "Request from \(info.provider)/\(info.model) timed out after \(Int(info.seconds.rounded()))s."
        }
    }

    var providerHTTPFailure: ProviderHTTPError? {
        if case .providerHTTP(let failure) = self { return failure }
        return nil
    }

    var timeoutInfo: RequestTimeoutInfo? {
        if case .timeout(let info) = self { return info }
        return nil
    }
}

final class AgentClient {
    private struct FallbackAttempt {
        let name: String
        let settings: AISettings
        let token: String
        let isPrimary: Bool
        let key: String
    }

    private let fallbackLog: (@Sendable (String) -> Void)?
    private let fallbackLock = NSLock()
    private var activeFallback: (name: String, settings: AISettings, token: String, key: String)?

    static let defaultRequestTimeout: TimeInterval = 180
    static let defaultResourceTimeout: TimeInterval = 300
    /// Model listing (GET /models) and token test calls stay snappy.
    static let shortRequestTimeout: TimeInterval = 25
    static let shortResourceTimeout: TimeInterval = 30

    private let session: URLSession

    init(session: URLSession? = nil,
         timeoutIntervalForRequest: TimeInterval = AgentClient.defaultRequestTimeout,
         timeoutIntervalForResource: TimeInterval = AgentClient.defaultResourceTimeout,
         onFallback: (@Sendable (String) -> Void)? = nil) {
        self.fallbackLog = onFallback
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = timeoutIntervalForRequest
            configuration.timeoutIntervalForResource = timeoutIntervalForResource
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    private static func profileKey(_ settings: AISettings) -> String {
        let base = settings.trimmedBaseURL.isEmpty ? settings.provider.defaultBaseURL : settings.trimmedBaseURL
        return "\(settings.provider.rawValue)|\(AIProfile.normalizedBase(base))|\(settings.trimmedModel.lowercased())"
    }

    private static func profileLabel(_ settings: AISettings) -> String {
        "\(settings.provider.rawValue) · \(settings.trimmedModel.isEmpty ? "default model" : settings.trimmedModel)"
    }

    private func attempts(primarySettings: AISettings, primaryToken: String) -> [FallbackAttempt] {
        let primaryKey = Self.profileKey(primarySettings)
        var baseName = Self.profileLabel(primarySettings)
        var baseSettings = primarySettings
        var baseToken = primaryToken
        var baseIsPrimary = true
        var baseKey = primaryKey
        fallbackLock.lock()
        let active = activeFallback
        fallbackLock.unlock()
        if let active {
            baseName = active.name
            baseSettings = active.settings
            baseToken = active.token
            baseIsPrimary = false
            baseKey = active.key
        }
        var result: [FallbackAttempt] = [FallbackAttempt(name: baseName, settings: baseSettings, token: baseToken, isPrimary: baseIsPrimary, key: baseKey)]
        var seen: Set<String> = [baseKey]
        for profile in AIFallbackChainStore.profiles() {
            guard seen.insert(profile.key).inserted else { continue }
            guard profile.validationError() == nil else { continue }
            let token = profile.token
            guard !profile.provider.requiresKey || !token.isEmpty else { continue }
            var attemptSettings = profile.settings
            var attemptName = profile.displayName
            if attemptSettings.provider == .codex, CodexOAuth.isAuxiliaryGenerationModel(attemptSettings.trimmedModel) {
                attemptSettings.model = ""
                attemptName = Self.profileLabel(attemptSettings)
            }
            result.append(FallbackAttempt(name: attemptName, settings: attemptSettings, token: token, isPrimary: false, key: profile.key))
        }
        return result
    }

    private func emitFallback(_ line: String) {
        fallbackLog?(line)
        AIFallbackChainStore.recordSwitch(line)
    }

    private func rememberFallback(_ attempt: FallbackAttempt) {
        fallbackLock.lock()
        activeFallback = (attempt.name, attempt.settings, attempt.token, attempt.key)
        fallbackLock.unlock()
    }

    private func performFallback<T>(
        primarySettings: AISettings,
        primaryToken: String,
        operation: (AISettings, String) async throws -> T
    ) async throws -> T {
        let list = attempts(primarySettings: primarySettings, primaryToken: primaryToken)
        var primaryError: Error?
        var previousError: Error?
        var previousName = list.first?.name ?? ""
        for (index, attempt) in list.enumerated() {
            if index > 0 {
                let reason = previousError.map { AIFallbackPolicy.reason(for: $0) } ?? "request failed"
                emitFallback("Fallback model: switching from \(previousName) to \(attempt.name) (fallback \(index)/\(list.count - 1)) — \(reason).")
            }
            do {
                let value = try await operation(attempt.settings, attempt.token)
                if !attempt.isPrimary { rememberFallback(attempt) }
                return value
            } catch {
                if index == 0 {
                    primaryError = error
                    if list.count == 1 || !AIFallbackPolicy.isEligible(error) {
                        throw error
                    }
                } else {
                    emitFallback("Fallback model \(attempt.name) failed — \(error.localizedDescription)")
                    if index == list.count - 1 {
                        throw primaryError ?? error
                    }
                }
                previousError = error
                previousName = attempt.name
            }
        }
        throw primaryError ?? AgentError.configuration("No AI provider attempt could be started.")
    }

    /// The provider answered with an empty assistant message / empty tool
    /// response (common with reasoning models that "stop" without output).
    static func isEmptyAssistantResponse(_ error: Error) -> Bool {
        guard let agentError = error as? AgentError else { return false }
        guard case .invalidResponse(let message) = agentError else { return false }
        let lower = message.lowercased()
        return lower.contains("empty message") || lower.contains("empty tool response")
    }

    static let emptyResponseContinuePrompt = "You ended without a message — continue the task or say you're done."

    func complete(messages: [AgentMessage], settings: AISettings, token: String, maxOutputTokens: Int? = nil) async throws -> String {
        try Task.checkCancellation()
        if let stop = AgentUsageStore.budgetStopReason() {
            throw AgentBudgetExceededError(reason: stop)
        }
        do {
            return try await performFallback(primarySettings: settings, primaryToken: token) { attemptSettings, attemptToken in
                try await self.rawComplete(messages: messages, settings: attemptSettings, token: attemptToken, maxOutputTokens: maxOutputTokens)
            }
        } catch {
            guard Self.isEmptyAssistantResponse(error), !Task.isCancelled else { throw error }
            Self.logEmptyResponseRetry(fallbackLog)
            let nudged = messages + [AgentMessage(role: .user, content: Self.emptyResponseContinuePrompt)]
            return try await performFallback(primarySettings: settings, primaryToken: token) { attemptSettings, attemptToken in
                try await self.rawComplete(messages: nudged, settings: attemptSettings, token: attemptToken, maxOutputTokens: maxOutputTokens)
            }
        }
    }

    private static func logEmptyResponseRetry(_ log: (@Sendable (String) -> Void)?) {
        log?("The provider returned an empty message — retrying once with a continue prompt.")
    }

    private func rawComplete(messages: [AgentMessage], settings: AISettings, token: String, maxOutputTokens: Int? = nil) async throws -> String {
        try Task.checkCancellation()
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if let issue = settings.validationError(token: key) {
            throw AgentError.configuration(issue)
        }
        let base = settings.trimmedBaseURL
        if settings.provider == .codex {
            return try await completeCodexText(messages: messages, settings: settings)
        }
        switch settings.provider.apiFormat {
        case .openAI:
            return try await completeOpenAI(messages: messages, settings: settings, base: base, key: key, maxOutputTokens: maxOutputTokens)
        case .anthropic:
            return try await completeAnthropic(messages: messages, settings: settings, base: base, key: key, maxOutputTokens: maxOutputTokens)
        case .google:
            return try await completeGoogle(messages: messages, settings: settings, base: base, key: key, maxOutputTokens: maxOutputTokens)
        case .foundationModels:
            return try await AppleFoundationModelsProvider.complete(messages: messages, maxOutputTokens: maxOutputTokens)
        }
    }

    /// Tool-calling completion used by the workspace tools loop. Returns either
    /// assistant text or one or more tool calls. Providers that reject tool
    /// schemas surface an error the caller can turn into a text-tool fallback.
    func completeWithTools(messages: [AgentMessage], settings: AISettings, token: String, tools: [AgentToolSpec], maxOutputTokens: Int? = nil) async throws -> AgentToolCompletion {
        try Task.checkCancellation()
        if tools.isEmpty {
            return AgentToolCompletion(text: try await complete(messages: messages, settings: settings, token: token, maxOutputTokens: maxOutputTokens), toolCalls: [])
        }
        if let stop = AgentUsageStore.budgetStopReason() {
            throw AgentBudgetExceededError(reason: stop)
        }
        do {
            return try await performFallback(primarySettings: settings, primaryToken: token) { attemptSettings, attemptToken in
                try await self.rawCompleteWithTools(messages: messages, settings: attemptSettings, token: attemptToken, tools: tools, maxOutputTokens: maxOutputTokens)
            }
        } catch {
            guard Self.isEmptyAssistantResponse(error), !Task.isCancelled else { throw error }
            Self.logEmptyResponseRetry(fallbackLog)
            let nudged = messages + [AgentMessage(role: .user, content: Self.emptyResponseContinuePrompt)]
            return try await performFallback(primarySettings: settings, primaryToken: token) { attemptSettings, attemptToken in
                try await self.rawCompleteWithTools(messages: nudged, settings: attemptSettings, token: attemptToken, tools: tools, maxOutputTokens: maxOutputTokens)
            }
        }
    }

    private func rawCompleteWithTools(messages: [AgentMessage], settings: AISettings, token: String, tools: [AgentToolSpec], maxOutputTokens: Int? = nil) async throws -> AgentToolCompletion {
        try Task.checkCancellation()
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if let issue = settings.validationError(token: key) {
            throw AgentError.configuration(issue)
        }
        guard !tools.isEmpty else {
            return AgentToolCompletion(text: try await rawComplete(messages: messages, settings: settings, token: token, maxOutputTokens: maxOutputTokens), toolCalls: [])
        }
        let base = settings.trimmedBaseURL
        if settings.provider == .codex {
            return try await completeCodexWithTools(messages: messages, settings: settings, tools: tools)
        }
        switch settings.provider.apiFormat {
        case .openAI:
            return try await completeOpenAIWithTools(messages: messages, settings: settings, base: base, key: key, tools: tools, maxOutputTokens: maxOutputTokens)
        case .anthropic:
            return try await completeAnthropicWithTools(messages: messages, settings: settings, base: base, key: key, tools: tools, maxOutputTokens: maxOutputTokens)
        case .google:
            return try await completeGoogleWithTools(messages: messages, settings: settings, base: base, key: key, tools: tools, maxOutputTokens: maxOutputTokens)
        case .foundationModels:
            let text = try await AppleFoundationModelsProvider.complete(messages: messages, maxOutputTokens: maxOutputTokens)
            return AgentToolCompletion(text: text, toolCalls: [])
        }
    }

    /// Executes a Codex CLI/OAuth fallback attempt for plain text completions.
    /// AIProvider's HTTP path cannot call `codex-cli://local`, so Codex
    /// fallback profiles previously failed and surfaced the primary error.
    private func completeCodexText(messages: [AgentMessage], settings: AISettings) async throws -> String {
        let normalizedModel = CodexOAuth.generationModelID(settings.trimmedModel)
        if CodexOAuth.isConnected() {
            return try await CodexOAuth.complete(messages: messages, model: normalizedModel)
        }
        let transcript = Self.codexTranscript(messages)
        return try await CodexCLI.complete(prompt: transcript, model: normalizedModel, apiKey: nil)
    }

    /// Executes a Codex CLI/OAuth fallback attempt inside the workspace tool
    /// loop. Codex OAuth can use native tools; local Codex CLI uses the text
    /// tool protocol and CodingAgent parses its <tool_call> blocks.
    private func completeCodexWithTools(messages: [AgentMessage], settings: AISettings, tools: [AgentToolSpec]) async throws -> AgentToolCompletion {
        let normalizedModel = CodexOAuth.generationModelID(settings.trimmedModel)
        if CodexOAuth.isConnected() {
            do {
                return try await CodexOAuth.completeWithTools(messages: messages, model: normalizedModel, tools: tools)
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                let message = error.localizedDescription.lowercased()
                let unsupported = message.contains("tool") || message.contains("unsupported") || message.contains("400") || message.contains("invalid_request") || message.contains("no final message")
                guard unsupported else { throw error }
                fallbackLog?("Codex OAuth native tools unavailable for this request — falling back to the Codex text tool protocol.")
            }
        }
        let protocolSection = """

        === WORKSPACE TOOL TEXT PROTOCOL ===
        Native tool calling is unavailable for this provider/model. To use a workspace tool, emit one or more blocks in this exact form and nothing else for this turn:
        <tool_call>{"name":"TOOL_NAME","arguments":{...}}</tool_call>
        Available tools and JSON arguments:
        \(tools.map { "- \($0.name): \($0.description)" }.joined(separator: "\n"))
        Use only relative paths inside the workspace. Wait for the tool results message before continuing. When done, return the required final answer with ===FILE blocks and no <tool_call> blocks.
        """
        var promptMessages = messages
        if let index = promptMessages.firstIndex(where: { $0.role == .system }) {
            promptMessages[index] = AgentMessage(role: .system, content: promptMessages[index].content + protocolSection)
        } else {
            promptMessages.insert(AgentMessage(role: .system, content: protocolSection), at: 0)
        }
        let transcript = Self.codexTranscript(promptMessages)
        let text = try await CodexCLI.complete(prompt: transcript, model: normalizedModel, apiKey: nil)
        return AgentToolCompletion(text: text, toolCalls: [])
    }

    /// Formats the stored conversation (including assistant tool calls and tool
    /// results from earlier HTTP rounds) for `codex exec` stdin.
    static func codexTranscript(_ messages: [AgentMessage]) -> String {
        messages.map { message in
            var part = "[\(message.role.rawValue.uppercased())]\n\(message.content)"
            if !message.toolCalls.isEmpty, !message.content.contains("<tool_call>") {
                let calls = message.toolCalls.map { call in
                    "<tool_call>{\"name\":\"\(call.name)\",\"arguments\":\(call.arguments)}</tool_call>"
                }.joined(separator: "\n")
                part += (part.hasSuffix("\n") ? "" : "\n") + calls
            }
            return part
        }.joined(separator: "\n\n")
    }

    private func completeOpenAIWithTools(messages: [AgentMessage], settings: AISettings, base: String, key: String, tools: [AgentToolSpec], maxOutputTokens: Int?) async throws -> AgentToolCompletion {
        let url = try endpoint(base, "chat/completions")
        var headers: [String: String] = [:]
        let requestKey = key.isEmpty ? (settings.provider.anonymousToken ?? "") : key
        if !requestKey.isEmpty { headers["Authorization"] = "Bearer \(requestKey)" }
        for (name, value) in settings.provider.extraRequestHeaders { headers[name] = value }
        if settings.provider == .openRouter {
            headers["HTTP-Referer"] = "https://github.com/jphermans/ios-build-assistant"
            headers["X-Title"] = "iOS Build Assistant"
        }
        var payload: [String: Any] = [
            "model": settings.trimmedModel,
            "messages": Self.openAIMessages(messages),
            "tools": tools.map(\.openAISchema),
            "tool_choice": "auto",
        ]
        if let maxOutputTokens { payload["max_tokens"] = maxOutputTokens }
        let data = try await send(try makeRequest(url: url, headers: headers, body: payload), settings: settings)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw AgentError.invalidResponse("The provider returned an unexpected tool response.")
        }
        var text = ""
        if let rawText = message["content"] as? String {
            text = rawText
        } else if let parts = message["content"] as? [[String: Any]] {
            text = parts.compactMap { $0["text"] as? String }.joined()
        }
        var calls: [AgentToolCall] = []
        if let rawCalls = message["tool_calls"] as? [[String: Any]] {
            for (index, raw) in rawCalls.enumerated() {
                let function = raw["function"] as? [String: Any] ?? [:]
                guard let name = function["name"] as? String, !name.isEmpty else { continue }
                let arguments: String
                if let rawArguments = function["arguments"] as? String {
                    arguments = rawArguments.isEmpty ? "{}" : rawArguments
                } else if let object = function["arguments"] as? [String: Any],
                          let encoded = try? JSONSerialization.data(withJSONObject: object),
                          let string = String(data: encoded, encoding: .utf8) {
                    arguments = string
                } else {
                    arguments = "{}"
                }
                let id = raw["id"] as? String ?? "call_\(index)_\(UUID().uuidString.prefix(8))"
                calls.append(AgentToolCall(id: id, name: name, arguments: arguments))
            }
        }
        if text.isEmpty && calls.isEmpty {
            throw AgentError.invalidResponse("The provider returned an empty tool response.")
        }
        return AgentToolCompletion(text: text, toolCalls: calls)
    }

    private func completeAnthropicWithTools(messages: [AgentMessage], settings: AISettings, base: String, key: String, tools: [AgentToolSpec], maxOutputTokens: Int?) async throws -> AgentToolCompletion {
        let url = try endpoint(base, "messages")
        let system = messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n\n")
        let turns = Self.anthropicTurns(messages)
        var payload: [String: Any] = [
            "model": settings.trimmedModel,
            "max_tokens": maxOutputTokens ?? 8192,
            "messages": turns,
            "tools": tools.map { tool in
                [
                    "name": tool.name,
                    "description": tool.description,
                    "input_schema": tool.parameters,
                ] as [String: Any]
            },
        ]
        if !system.isEmpty { payload["system"] = system }
        let headers = ["x-api-key": key, "anthropic-version": "2023-06-01"]
        let data = try await send(try makeRequest(url: url, headers: headers, body: payload), settings: settings)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blocks = json["content"] as? [[String: Any]] else {
            throw AgentError.invalidResponse("The provider returned an unexpected tool response.")
        }
        var text = ""
        var calls: [AgentToolCall] = []
        for block in blocks {
            switch block["type"] as? String {
            case "text":
                if let value = block["text"] as? String { text += value }
            case "tool_use":
                guard let name = block["name"] as? String, !name.isEmpty else { continue }
                let id = block["id"] as? String ?? "call_\(calls.count)_\(UUID().uuidString.prefix(8))"
                let input = block["input"] as? [String: Any] ?? [:]
                let arguments = (try? JSONSerialization.data(withJSONObject: input)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                calls.append(AgentToolCall(id: id, name: name, arguments: arguments))
            default:
                continue
            }
        }
        if text.isEmpty && calls.isEmpty {
            throw AgentError.invalidResponse("The provider returned an empty tool response.")
        }
        return AgentToolCompletion(text: text, toolCalls: calls)
    }

    private func completeGoogleWithTools(messages: [AgentMessage], settings: AISettings, base: String, key: String, tools: [AgentToolSpec], maxOutputTokens: Int?) async throws -> AgentToolCompletion {
        let rawModel = settings.trimmedModel.hasPrefix("models/") ? String(settings.trimmedModel.dropFirst("models/".count)) : settings.trimmedModel
        let encodedModel = rawModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rawModel
        let url = try endpoint(base, "models/\(encodedModel):generateContent")
        let system = messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n\n")
        let turns = Self.googleContents(messages)
        let declarations = tools.map { tool -> [String: Any] in
            [
                "name": tool.name,
                "description": tool.description,
                "parameters": Self.googleCompatibleSchema(tool.parameters),
            ]
        }
        var payload: [String: Any] = [
            "contents": turns,
            "tools": [["functionDeclarations": declarations]],
        ]
        if !system.isEmpty { payload["systemInstruction"] = ["parts": [["text": system]]] }
        if let maxOutputTokens { payload["generationConfig"] = ["maxOutputTokens": maxOutputTokens] }
        let headers = ["x-goog-api-key": key]
        let data = try await send(try makeRequest(url: url, headers: headers, body: payload), settings: settings)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AgentError.invalidResponse("The provider returned an unexpected tool response.")
        }
        var text = ""
        var calls: [AgentToolCall] = []
        if let candidates = json["candidates"] as? [[String: Any]],
           let content = candidates.first?["content"] as? [String: Any],
           let parts = content["parts"] as? [[String: Any]] {
            for part in parts {
                if let value = part["text"] as? String { text += value }
                if let call = part["functionCall"] as? [String: Any],
                   let name = call["name"] as? String, !name.isEmpty {
                    let args = call["args"] as? [String: Any] ?? [:]
                    let arguments = (try? JSONSerialization.data(withJSONObject: args)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                    calls.append(AgentToolCall(id: "call_\(calls.count)_\(UUID().uuidString.prefix(8))", name: name, arguments: arguments))
                }
            }
        }
        if let feedback = json["promptFeedback"] as? [String: Any], let reason = feedback["blockReason"] as? String {
            throw AgentError.invalidResponse("The provider blocked the prompt: \(reason).")
        }
        if text.isEmpty && calls.isEmpty {
            throw AgentError.invalidResponse("The provider returned an empty tool response.")
        }
        return AgentToolCompletion(text: text, toolCalls: calls)
    }

    /// Gemini function declarations accept a subset of JSON Schema; strip the
    /// unsupported `additionalProperties` keyword recursively.
    private static func googleCompatibleSchema(_ schema: Any) -> Any {
        if var dict = schema as? [String: Any] {
            dict.removeValue(forKey: "additionalProperties")
            for (key, value) in dict {
                if key == "properties", let properties = value as? [String: Any] {
                    dict[key] = properties.mapValues { googleCompatibleSchema($0) }
                } else if key == "items" {
                    dict[key] = googleCompatibleSchema(value)
                }
            }
            return dict
        }
        return schema
    }

    private func endpoint(_ base: String, _ path: String) throws -> URL {
        let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
        guard let url = URL(string: trimmed + "/" + path) else {
            throw AgentError.configuration("Enter a valid base URL.")
        }
        return url
    }

    /// True for URLSession timeout failures (`URLError.timedOut` / NSURLErrorTimedOut).
    static func isTimeoutError(_ error: Error) -> Bool {
        if let urlError = error as? URLError, urlError.code == .timedOut { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorTimedOut
    }

    /// True when a request was cancelled (Task cancellation or URLSession cancel).
    static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }

    /// Sends one provider request with in-profile retry/backoff
    /// (AgentRequestRetry): retries 429/5xx/timeouts and unreachable-network
    /// errors with exponential backoff and Retry-After, never retries auth,
    /// bad-request or certificate failures, and stops immediately on cancel.
    private func send(_ request: URLRequest, settings: AISettings) async throws -> Data {
        // Start the local model server (LM Studio / Ollama) when a prompt runs
        // against a stopped local endpoint, instead of failing the request.
        if !LocalModelServer.autoStartGloballyDisabled {
            await LocalModelServer.ensureRunning(baseURL: settings.baseURL, session: session)
        }
        let maxAttempts = AgentRequestRetry.maxAttempts
        var attempt = 0
        while true {
            try Task.checkCancellation()
            attempt += 1
            let mapped: Error
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw AgentError.http("The provider returned an unexpected response.")
                }
                if (200..<300).contains(http.statusCode) {
                    AgentUsageStore.recordResponse(data: data, settings: settings, requestBodyBytes: request.httpBody?.count)
                    return data
                }
                mapped = AgentError.providerHTTP(Self.providerHTTPError(from: data, response: http))
            } catch let error as AgentError {
                mapped = error
            } catch {
                if Self.isCancellationError(error) || Task.isCancelled {
                    throw CancellationError()
                }
                if Self.isTimeoutError(error) {
                    let seconds = request.timeoutInterval > 0 ? request.timeoutInterval : session.configuration.timeoutIntervalForRequest
                    mapped = AgentError.timeout(RequestTimeoutInfo(provider: settings.provider.rawValue, model: settings.trimmedModel, seconds: seconds))
                } else {
                    let message = "Could not reach the provider: \(error.localizedDescription)"
                    if let urlError = error as? URLError, urlError.code == .serverCertificateUntrusted || urlError.code == .serverCertificateHasBadDate || urlError.code == .serverCertificateHasUnknownRoot || urlError.code == .serverCertificateNotYetValid || urlError.code == .secureConnectionFailed {
                        throw AgentError.http(message)
                    }
                    mapped = AgentError.http(message)
                }
            }
            // When the user configured a fallback profile chain, switch profile
            // immediately for errors the chain can handle instead of retrying
            // the failing primary in place first.
            if attempts(primarySettings: settings, primaryToken: "").count > 1, AIFallbackPolicy.isEligible(mapped) {
                throw mapped
            }
            if let delay = AgentRequestRetry.delay(for: mapped, failedAttempt: attempt), attempt < maxAttempts {
                let reason: String
                if let failure = (mapped as? AgentError)?.providerHTTPFailure {
                    reason = "HTTP \(failure.status)"
                } else if let info = (mapped as? AgentError)?.timeoutInfo {
                    reason = "timeout after \(Int(info.seconds.rounded()))s"
                } else {
                    reason = "request failed"
                }
                fallbackLog?(AgentRequestRetry.retryMessage(attempt: attempt, maxAttempts: maxAttempts, delay: delay, reason: reason))
                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch {
                    throw CancellationError()
                }
                continue
            }
            throw mapped
        }
    }

    private static func providerHTTPError(from data: Data, response: HTTPURLResponse) -> ProviderHTTPError {
        let status = response.statusCode
        let message = errorMessage(from: data, status: status)
        let bodyText = String(decoding: data.prefix(4000), as: UTF8.self).lowercased()
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let errorObject = json?["error"] as? [String: Any]
        let metadata = errorObject?["metadata"] as? [String: Any]
        let errorType = (metadata?["error_type"] as? String) ?? (errorObject?["type"] as? String) ?? (errorObject?["status"] as? String)
        let providerCode: String?
        if let code = metadata?["provider_code"] as? String {
            providerCode = code
        } else if let code = metadata?["provider_code"] as? Int {
            providerCode = String(code)
        } else {
            providerCode = nil
        }

        let retryAfter = parseRetryAfter(response.value(forHTTPHeaderField: "Retry-After"))
            ?? parseRetryDelayFromBody(data)
        let rateLimitReset = parseRateLimitReset(response.value(forHTTPHeaderField: "X-RateLimit-Reset"))
        let hasRateLimitHeaders = response.value(forHTTPHeaderField: "X-RateLimit-Limit") != nil
            || response.value(forHTTPHeaderField: "X-RateLimit-Remaining") != nil
            || response.value(forHTTPHeaderField: "X-RateLimit-Reset") != nil

        return ProviderHTTPError(
            status: status,
            message: message,
            retryAfter: retryAfter,
            rateLimitReset: rateLimitReset,
            hasRateLimitHeaders: hasRateLimitHeaders,
            errorType: errorType,
            providerCode: providerCode,
            bodyText: bodyText
        )
    }

    private static func parseRetryAfter(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let seconds = Double(raw) {
            return Date().addingTimeInterval(min(max(seconds, 0), 86_400))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        if let date = formatter.date(from: raw) { return date }
        return nil
    }

    /// OpenRouter documents X-RateLimit-Reset as milliseconds since the Unix
    /// epoch; other providers use seconds or a delta in seconds.
    private static func parseRateLimitReset(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let value = Double(raw) {
            if value > 1_000_000_000_000 { return Date(timeIntervalSince1970: value / 1000) }
            if value > 1_000_000_000 { return Date(timeIntervalSince1970: value) }
            return Date().addingTimeInterval(min(max(value, 0), 86_400))
        }
        let lower = raw.lowercased()
        if lower.hasSuffix("ms"), let ms = Double(lower.dropLast(2)) { return Date().addingTimeInterval(min(max(ms / 1000, 0), 86_400)) }
        if lower.hasSuffix("s"), let s = Double(lower.dropLast()) { return Date().addingTimeInterval(min(max(s, 0), 86_400)) }
        return nil
    }

    /// Gemini includes `"retryDelay": "17s"` in google.rpc.RetryInfo details.
    private static func parseRetryDelayFromBody(_ data: Data) -> Date? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let patterns = [
            #""retryDelay"\s*:\s*"(\d+(?:\.\d+)?)s""#,
            #"(?i)try again in\s+(\d+(?:\.\d+)?)\s*(seconds?|secs?|s|minutes?|mins?|m)\b"#,
        ]
        for (index, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  match.numberOfRanges >= 2,
                  let valueRange = Range(match.range(at: 1), in: text),
                  let value = Double(text[valueRange]) else { continue }
            var seconds = value
            if index == 1, match.numberOfRanges >= 3, let unitRange = Range(match.range(at: 2), in: text) {
                let unit = text[unitRange].lowercased()
                if unit.hasPrefix("m") { seconds *= 60 }
            }
            return Date().addingTimeInterval(min(max(seconds, 0), 86_400))
        }
        return nil
    }

    private func makeRequest(url: URL, headers: [String: String], body: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let configuredTimeout = session.configuration.timeoutIntervalForRequest
        request.timeoutInterval = configuredTimeout > 0 ? configuredTimeout : Self.defaultRequestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// OpenAI-compatible chat messages: plain string content for text-only
    /// turns and an array of text + image_url data-URI parts when images are
    /// attached (vision models expect `image_url` data URIs).
    static func openAIMessages(_ messages: [AgentMessage]) -> [[String: Any]] {
        messages.map { message in
            if message.role == .tool {
                return [
                    "role": "tool",
                    "tool_call_id": message.toolCallID ?? "",
                    "content": message.content,
                ]
            }
            let content: Any
            if message.images.isEmpty {
                content = message.content
            } else {
                var parts: [[String: Any]] = []
                if !message.content.isEmpty {
                    parts.append(["type": "text", "text": message.content])
                }
                for image in message.images {
                    parts.append([
                        "type": "image_url",
                        "image_url": ["url": "data:\(image.mimeType);base64,\(image.base64)"],
                    ])
                }
                content = parts
            }
            var object: [String: Any] = ["role": message.role.rawValue, "content": content]
            if !message.toolCalls.isEmpty {
                object["tool_calls"] = message.toolCalls.map { call in
                    [
                        "id": call.id,
                        "type": "function",
                        "function": [
                            "name": call.name,
                            "arguments": call.arguments,
                        ],
                    ]
                }
            }
            return object
        }
    }

    /// Anthropic Messages API turns: system messages are sent separately;
    /// image turns use `image` content blocks with base64 sources.
    static func anthropicTurns(_ messages: [AgentMessage]) -> [[String: Any]] {
        messages.filter { $0.role != .system }.map { message in
            if message.role == .tool {
                let block: [String: Any] = [
                    "type": "tool_result",
                    "tool_use_id": message.toolCallID ?? "",
                    "content": message.content,
                ]
                return ["role": "user", "content": [block]]
            }
            let role = message.role == .assistant ? "assistant" : "user"
            let content: Any
            if !message.toolCalls.isEmpty {
                var blocks: [[String: Any]] = []
                if !message.content.isEmpty {
                    blocks.append(["type": "text", "text": message.content])
                }
                for call in message.toolCalls {
                    blocks.append([
                        "type": "tool_use",
                        "id": call.id,
                        "name": call.name,
                        "input": toolArgumentsObject(call.arguments),
                    ])
                }
                content = blocks
            } else if message.images.isEmpty {
                content = message.content
            } else {
                var blocks: [[String: Any]] = []
                if !message.content.isEmpty {
                    blocks.append(["type": "text", "text": message.content])
                }
                for image in message.images {
                    blocks.append([
                        "type": "image",
                        "source": [
                            "type": "base64",
                            "media_type": image.mimeType,
                            "data": image.base64,
                        ],
                    ])
                }
                content = blocks
            }
            return ["role": role, "content": content]
        }
    }

    /// Google Gemini contents: user/model turns with `text` and `inlineData`
    /// parts for attached images.
    static func googleContents(_ messages: [AgentMessage]) -> [[String: Any]] {
        messages.filter { $0.role != .system }.map { message in
            if message.role == .tool {
                let parts: [[String: Any]] = [[
                    "functionResponse": [
                        "name": message.toolName ?? "tool",
                        "response": ["result": message.content],
                    ],
                ]]
                return ["role": "user", "parts": parts]
            }
            var parts: [[String: Any]] = []
            if !message.content.isEmpty || (message.images.isEmpty && message.toolCalls.isEmpty) {
                parts.append(["text": message.content])
            }
            for image in message.images {
                parts.append([
                    "inlineData": [
                        "mimeType": image.mimeType,
                        "data": image.base64,
                    ],
                ])
            }
            for call in message.toolCalls {
                parts.append([
                    "functionCall": [
                        "name": call.name,
                        "args": toolArgumentsObject(call.arguments),
                    ],
                ])
            }
            return [
                "role": message.role == .assistant ? "model" : "user",
                "parts": parts,
            ]
        }
    }

    private static func toolArgumentsObject(_ raw: String) -> [String: Any] {
        if let data = raw.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return object
        }
        return [:]
    }

    private func completeOpenAI(messages: [AgentMessage], settings: AISettings, base: String, key: String, maxOutputTokens: Int?) async throws -> String {
        let url = try endpoint(base, "chat/completions")
        var headers: [String: String] = [:]
        let requestKey = key.isEmpty ? (settings.provider.anonymousToken ?? "") : key
        if !requestKey.isEmpty { headers["Authorization"] = "Bearer \(requestKey)" }
        for (name, value) in settings.provider.extraRequestHeaders { headers[name] = value }
        if settings.provider == .openRouter {
            headers["HTTP-Referer"] = "https://github.com/jphermans/ios-build-assistant"
            headers["X-Title"] = "iOS Build Assistant"
        }
        // NVIDIA NIM's edge proxy drops non-streaming requests after its idle
        // upstream timeout while reasoning/free models are still thinking. Send
        // stream: true for NVIDIA NIM so SSE chunks flow immediately and the
        // connection stays alive; aggregate the deltas into the final answer.
        let useStreaming = settings.provider == .nvidia
        if useStreaming { headers["Accept"] = "text/event-stream" }
        var payload: [String: Any] = [
            "model": settings.trimmedModel,
            "messages": Self.openAIMessages(messages),
        ]
        if useStreaming { payload["stream"] = true }
        if let maxOutputTokens { payload["max_tokens"] = maxOutputTokens }
        let data = try await send(try makeRequest(url: url, headers: headers, body: payload), settings: settings)
        if useStreaming {
            if let streamed = try parseOpenAIStream(data) { return streamed }
        }
        return try parseOpenAIMessage(data)
    }

    private func parseOpenAIMessage(_ data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw AgentError.invalidResponse("The provider returned an unexpected response.")
        }
        if let text = message["content"] as? String, !text.isEmpty { return text }
        if let parts = message["content"] as? [[String: Any]] {
            let text = parts.compactMap { $0["text"] as? String }.joined()
            if !text.isEmpty { return text }
        }
        throw AgentError.invalidResponse("The provider returned an empty message.")
    }

    /// Parses an OpenAI-compatible SSE stream (`data: {...}` lines) and returns
    /// the concatenated assistant content. Returns nil when the response was not
    /// SSE at all (so the caller can fall back to a normal JSON message).
    private func parseOpenAIStream(_ data: Data) throws -> String? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        var sawDataLine = false
        var output = ""
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix(":") else { continue }
            guard line.hasPrefix("data:") else { continue }
            sawDataLine = true
            let payload = line.dropFirst("data:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            if payload == "[DONE]" { break }
            guard let chunkData = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: chunkData) as? [String: Any] else { continue }
            if let error = json["error"] {
                let message: String
                if let dict = error as? [String: Any], let text = dict["message"] as? String {
                    message = text
                } else {
                    message = "\(error)"
                }
                throw AgentError.http("The provider streamed an error: \(message)")
            }
            guard let choices = json["choices"] as? [[String: Any]], let first = choices.first else { continue }
            if let delta = first["delta"] as? [String: Any] {
                if let content = delta["content"] as? String {
                    output += content
                } else if let parts = delta["content"] as? [[String: Any]] {
                    output += parts.compactMap { $0["text"] as? String }.joined()
                }
            } else if let message = first["message"] as? [String: Any], let content = message["content"] as? String {
                output += content
            } else if let content = first["text"] as? String {
                output += content
            }
        }
        guard sawDataLine else { return nil }
        guard !output.isEmpty else {
            throw AgentError.invalidResponse("The provider returned an empty message.")
        }
        return output
    }

    private func completeAnthropic(messages: [AgentMessage], settings: AISettings, base: String, key: String, maxOutputTokens: Int?) async throws -> String {
        let url = try endpoint(base, "messages")
        let system = messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n\n")
        let turns = Self.anthropicTurns(messages)
        var payload: [String: Any] = [
            "model": settings.trimmedModel,
            "max_tokens": maxOutputTokens ?? 8192,
            "messages": turns,
        ]
        if !system.isEmpty { payload["system"] = system }
        let headers = ["x-api-key": key, "anthropic-version": "2023-06-01"]
        let data = try await send(try makeRequest(url: url, headers: headers, body: payload), settings: settings)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blocks = json["content"] as? [[String: Any]] else {
            throw AgentError.invalidResponse("The provider returned an unexpected response.")
        }
        let text = blocks.compactMap { block -> String? in
            guard block["type"] as? String == "text" else { return nil }
            return block["text"] as? String
        }.joined()
        if !text.isEmpty { return text }
        throw AgentError.invalidResponse("The provider returned an empty message.")
    }

    private func completeGoogle(messages: [AgentMessage], settings: AISettings, base: String, key: String, maxOutputTokens: Int?) async throws -> String {
        let rawModel = settings.trimmedModel.hasPrefix("models/") ? String(settings.trimmedModel.dropFirst("models/".count)) : settings.trimmedModel
        let encodedModel = rawModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rawModel
        let url = try endpoint(base, "models/\(encodedModel):generateContent")
        let system = messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n\n")
        let turns = Self.googleContents(messages)
        var payload: [String: Any] = ["contents": turns]
        if !system.isEmpty { payload["systemInstruction"] = ["parts": [["text": system]]] }
        if let maxOutputTokens { payload["generationConfig"] = ["maxOutputTokens": maxOutputTokens] }
        let headers = ["x-goog-api-key": key]
        let data = try await send(try makeRequest(url: url, headers: headers, body: payload), settings: settings)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AgentError.invalidResponse("The provider returned an unexpected response.")
        }
        if let candidates = json["candidates"] as? [[String: Any]],
           let content = candidates.first?["content"] as? [String: Any],
           let parts = content["parts"] as? [[String: Any]] {
            let text = parts.compactMap { $0["text"] as? String }.joined()
            if !text.isEmpty { return text }
        }
        if let feedback = json["promptFeedback"] as? [String: Any], let reason = feedback["blockReason"] as? String {
            throw AgentError.invalidResponse("The provider blocked the prompt: \(reason).")
        }
        throw AgentError.invalidResponse("The provider returned an empty message.")
    }

    private static func errorMessage(from data: Data, status: Int) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = json["error"] as? [String: Any], let message = error["message"] as? String {
                return "Provider error (\(status)): \(message)"
            }
            if let message = json["error"] as? String { return "Provider error (\(status)): \(message)" }
            if let message = json["message"] as? String { return "Provider error (\(status)): \(message)" }
        }
        let raw = String(decoding: data.prefix(400), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if status == 404, raw.lowercased().contains("page not found") {
            return "Provider returned HTTP 404: page not found — the model may not support /chat/completions or the base URL path is wrong. Choose a chat/coding model and make sure the base URL ends in /v1."
        }
        return raw.isEmpty ? "Provider returned HTTP \(status)." : "Provider returned HTTP \(status): \(raw)"
    }
}
