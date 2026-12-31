// LOS MODELOS DE LOPI (v1.19.0, ADR 0129). La web enseña esta lista y /api/chat solo acepta estas claves: nadie puede pedir otro modelo.
// Los tres son abiertos, los ejecuta Cloudflare, saben usar herramientas y entran en la cuota diaria sin plan de pago (comprobado el 31-12-2026).
//   maxTokens   incluye lo que el modelo razona por dentro: con poco, se queda sin sitio para contestar
//   oneSystem   su plantilla solo admite instrucciones al principio: las de después van como un mensaje más
//   neurons     lo que gasta por millón de tokens [entrada, salida], según las tarifas de Cloudflare
export const MODELS = [
  { key: 'gpt-oss', id: '@cf/openai/gpt-oss-120b', name: 'GPT-OSS 120B', maxTokens: 1500, neurons: [31818, 68182] },
  { key: 'glm', id: '@cf/zai-org/glm-4.7-flash', name: 'GLM 4.7 Flash', maxTokens: 4000, oneSystem: true, neurons: [5500, 36400] },
  { key: 'qwen', id: '@cf/qwen/qwen3.8-27b', name: 'Qwen3.8 27B', maxTokens: 4000, oneSystem: true, neurons: [40909, 290909] },
]
export const DEFAULT_MODEL = MODELS[0]
export const findModel = (key) => MODELS.find((m) => m.key === key) ?? null
