-- AI services to choose from, so that only the key has to be typed. Used on
-- the Kindle (aisettings.lua) and by the browser page, which gets this list in
-- /api/info. No models here: they change too often, the service is asked.
--
-- An entry without an endpoint is "another service" with that request format.
return {
    { id = "deepseek", name = "DeepSeek", endpoint = "https://api.deepseek.com" },
    { id = "qwen", name = "Qwen (Alibaba Cloud)", endpoint = "https://dashscope.aliyuncs.com/compatible-mode/v1" },
    { id = "kimi", name = "Kimi (Moonshot)", endpoint = "https://api.moonshot.cn/v1" },
    { id = "glm", name = "GLM (Zhipu)", endpoint = "https://open.bigmodel.cn/api/paas/v4" },
    { id = "doubao", name = "Doubao (Volcengine Ark)", endpoint = "https://ark.cn-beijing.volces.com/api/v3" },
    { id = "minimax", name = "MiniMax", endpoint = "https://api.minimaxi.com/v1" },
    { id = "hunyuan", name = "Hunyuan (Tencent)", endpoint = "https://api.hunyuan.cloud.tencent.com/v1" },
    { id = "siliconflow", name = "SiliconFlow", endpoint = "https://api.siliconflow.cn/v1" },
    { id = "openai", name = "OpenAI", endpoint = "https://api.openai.com/v1" },
    { id = "anthropic", name = "Claude (Anthropic)", endpoint = "https://api.anthropic.com" },
    { id = "gemini", name = "Gemini (Google)", endpoint = "https://generativelanguage.googleapis.com/v1beta/openai" },
    { id = "openrouter", name = "OpenRouter", endpoint = "https://openrouter.ai/api/v1" },
    { id = "other", name = "Other (OpenAI format)", format = "openai" },
    { id = "other-anthropic", name = "Other (Anthropic format)", format = "anthropic" },
}
