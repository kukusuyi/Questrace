export type ModelVendorKey = 'qwen' | 'deepseek' | 'kimi' | 'ofox' | 'openai' | 'openrouter' | 'custom'

export interface ModelVendorPreset {
  key: ModelVendorKey
  label: string
  providerType: string
  baseUrl: string
  defaultName: string
  models: readonly string[]
}

/**
 * 设置页“模型服务”可选的模型厂商。
 * baseUrl 会随厂商选择自动填入，仍允许用户修改为代理或私有网关地址。
 */
export const MODEL_VENDORS: readonly ModelVendorPreset[] = [
  {
    key: 'qwen',
    label: '通义千问（阿里云百炼）',
    providerType: 'qwen',
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    defaultName: 'qwen',
    models: [
      'qwen3.6-flash',
      'qwen3.6-plus',
      'qwen3.7-plus',
      'qwen3.7-max',
      'qwen3.8-flash',
      'qwen3.8-max',
      'qwen3.5-flash',
      'qwen3.5-plus',
      'qwen4-max',
    ],
  },
  {
    key: 'deepseek',
    label: 'DeepSeek',
    providerType: 'deepseek',
    baseUrl: 'https://api.deepseek.com',
    defaultName: 'deepseek',
    models: ['deepseek-flash', 'deepseek-v4-pro'],
  },
  {
    key: 'kimi',
    label: 'Kimi（月之暗面）',
    providerType: 'kimi',
    baseUrl: 'https://api.moonshot.cn/v1',
    defaultName: 'kimi',
    models: ['kimi-k3', 'kimi-k3.1-pro', 'kimi-k2.6', 'kimi-k2.5', 'kimi-k2.7-code'],
  },
  {
    key: 'ofox',
    label: 'OfoxAI（聚合）',
    providerType: 'openai_compatible',
    baseUrl: 'https://api.ofox.ai/v1',
    defaultName: 'ofox',
    models: [
      'openai/gpt-5.4-mini',
      'openai/gpt-5.4',
      'openai/gpt-5.5',
      'openai/gpt-6.2-sol',
      'anthropic/claude-sonnet-5',
      'anthropic/claude-sonnet-4.6',
      'google/gemini-3.8-flash',
      'deepseek/deepseek-v4.1-flash',
      'qwen/qwen3.6-flash',
      'moonshotai/kimi-k3',
      'z-ai/glm-5.3',
    ],
  },
  {
    key: 'openai',
    label: 'OpenAI',
    providerType: 'openai_compatible',
    baseUrl: 'https://api.openai.com/v1',
    defaultName: 'openai',
    models: ['gpt-5.4-mini', 'gpt-5.4', 'gpt-5.5', 'gpt-6.2-sol'],
  },
  {
    key: 'openrouter',
    label: 'OpenRouter',
    providerType: 'openai_compatible',
    baseUrl: 'https://openrouter.ai/api/v1',
    defaultName: 'openrouter',
    models: [
      'openai/gpt-5.4-mini',
      'anthropic/claude-sonnet-5',
      'google/gemini-3.8-flash',
      'deepseek/deepseek-v4.1-flash',
    ],
  },
  {
    key: 'custom',
    label: '自定义（OpenAI 兼容）',
    providerType: 'openai_compatible',
    baseUrl: '',
    defaultName: 'custom',
    models: [],
  },
]

const CUSTOM_VENDOR = MODEL_VENDORS[MODEL_VENDORS.length - 1]

export function getModelVendor(key: string | undefined): ModelVendorPreset | undefined {
  return MODEL_VENDORS.find((vendor) => vendor.key === key)
}

export function normalizeBaseUrl(url: string): string {
  return url.trim().replace(/\/+$/, '').toLowerCase()
}

/** 根据当前配置推断厂商，用于回显设置页的厂商下拉。 */
export function detectModelVendor(config: {
  provider_type?: string
  base_url?: string
  name?: string
}): ModelVendorPreset {
  const providerType = (config.provider_type ?? '').trim().toLowerCase()
  if (providerType && providerType !== 'openai_compatible') {
    return MODEL_VENDORS.find((vendor) => vendor.key === providerType) ?? CUSTOM_VENDOR
  }

  const baseUrl = normalizeBaseUrl(config.base_url ?? '')
  if (baseUrl) {
    const byUrl = MODEL_VENDORS.find(
      (vendor) => vendor.baseUrl && normalizeBaseUrl(vendor.baseUrl) === baseUrl,
    )
    if (byUrl) return byUrl
  }

  const name = (config.name ?? '').trim()
  if (name) {
    const byName = MODEL_VENDORS.find((vendor) => isServiceNameForVendor(name, vendor))
    if (byName) return byName
  }

  return CUSTOM_VENDOR
}

function isServiceNameForVendor(name: string, vendor: ModelVendorPreset): boolean {
  return name === vendor.defaultName || new RegExp(`^${vendor.defaultName}-\\d+$`).test(name)
}

/** 服务名称是否还是厂商自动生成的名字（切换厂商标时需要随之更新）。 */
export function isPresetServiceName(name: string): boolean {
  const value = name.trim()
  return !!value && MODEL_VENDORS.some((vendor) => isServiceNameForVendor(value, vendor))
}

/** 生成不与现有服务重名的默认服务名称。 */
export function nextServiceName(base: string, existing: readonly string[]): string {
  const taken = new Set(existing.map((name) => name.trim()).filter(Boolean))
  if (!taken.has(base)) return base
  let suffix = 2
  while (taken.has(`${base}-${suffix}`)) suffix += 1
  return `${base}-${suffix}`
}

export interface VendorConfigLike {
  name: string
  provider_type: string
  base_url: string
  model: string
}

/**
 * 在设置页切换模型厂商：写入协议与自动填充的接口地址；服务名称仍是自动命名时同步更新；
 * 原模型不属于新厂商预设时清空，等待用户选择或手动输入。
 */
export function applyVendorSelection<T extends VendorConfigLike>(
  item: T,
  key: string,
  otherNames: readonly string[],
): T {
  const vendor = getModelVendor(key)
  if (!vendor) return item
  item.provider_type = vendor.providerType
  item.base_url = vendor.baseUrl
  if (!item.name.trim() || isPresetServiceName(item.name)) {
    item.name = nextServiceName(vendor.defaultName, otherNames)
  }
  if (item.model && !vendor.models.includes(item.model)) item.model = ''
  return item
}
