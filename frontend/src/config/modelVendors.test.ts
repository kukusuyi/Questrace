import { describe, expect, it } from 'vitest'
import {
  MODEL_VENDORS,
  applyVendorSelection,
  detectModelVendor,
  getModelVendor,
  isPresetServiceName,
  nextServiceName,
  normalizeBaseUrl,
} from './modelVendors'

describe('modelVendors', () => {
  it('has unique keys, base urls for every preset except custom, and at least one preset model', () => {
    expect(new Set(MODEL_VENDORS.map(vendor => vendor.key)).size).toBe(MODEL_VENDORS.length)
    for (const vendor of MODEL_VENDORS) {
      if (vendor.key === 'custom') {
        expect(vendor.baseUrl).toBe('')
        expect(vendor.models).toEqual([])
        continue
      }
      expect(vendor.baseUrl).toMatch(/^https:\/\//)
      expect(vendor.models.length).toBeGreaterThan(0)
    }
  })

  it('detects vendors by provider_type, base url or preset service name', () => {
    expect(detectModelVendor({ provider_type: 'qwen', base_url: 'https://proxy.example.com/v1' }).key).toBe('qwen')
    expect(detectModelVendor({ provider_type: 'deepseek' }).key).toBe('deepseek')
    expect(detectModelVendor({ provider_type: 'kimi' }).key).toBe('kimi')
    expect(detectModelVendor({ provider_type: 'openai_compatible', base_url: 'https://api.ofox.ai/v1/' }).key).toBe('ofox')
    expect(detectModelVendor({ provider_type: 'openai_compatible', base_url: 'https://api.openai.com/v1' }).key).toBe('openai')
    expect(detectModelVendor({ provider_type: 'openai_compatible', base_url: 'https://openrouter.ai/api/v1' }).key).toBe('openrouter')
    expect(detectModelVendor({ provider_type: 'openai_compatible', base_url: 'https://gateway.example.com/v1' }).key).toBe('custom')
    expect(detectModelVendor({ base_url: '', name: 'kimi-2' }).key).toBe('kimi')
    expect(detectModelVendor({ base_url: '', name: 'my-service' }).key).toBe('custom')
  })

  it('normalizes base urls for comparison', () => {
    expect(normalizeBaseUrl(' HTTPS://API.OFOX.AI/v1/// ')).toBe('https://api.ofox.ai/v1')
  })

  it('detects preset service names and generates unique names', () => {
    expect(isPresetServiceName('qwen')).toBe(true)
    expect(isPresetServiceName('ofox-2')).toBe(true)
    expect(isPresetServiceName('我的模型')).toBe(false)
    expect(nextServiceName('qwen', [])).toBe('qwen')
    expect(nextServiceName('qwen', ['qwen'])).toBe('qwen-2')
    expect(nextServiceName('qwen', ['qwen', 'qwen-2'])).toBe('qwen-3')
    expect(getModelVendor('qwen')?.baseUrl).toContain('dashscope')
  })

  it('applies vendor selection: autofills base url, keeps custom service names, clears foreign models', () => {
    const existing = { name: 'qwen', provider_type: 'qwen', base_url: 'https://old.example.com', model: 'qwen3.6-flash' }
    applyVendorSelection(existing, 'deepseek', ['qwen'])
    expect(existing).toEqual({
      name: 'deepseek',
      provider_type: 'deepseek',
      base_url: 'https://api.deepseek.com',
      model: '',
    })

    const customNamed = { name: '我的模型', provider_type: 'openai_compatible', base_url: '', model: 'gpt系列' }
    applyVendorSelection(customNamed, 'ofox', ['我的模型'])
    expect(customNamed).toEqual({
      name: '我的模型',
      provider_type: 'openai_compatible',
      base_url: 'https://api.ofox.ai/v1',
      model: '',
    })

    const keptModel = { name: 'qwen', provider_type: 'qwen', base_url: '', model: 'qwen3.6-flash' }
    applyVendorSelection(keptModel, 'qwen', [])
    expect(keptModel.model).toBe('qwen3.6-flash')

    const duplicate = { name: 'deepseek', provider_type: 'deepseek', base_url: '', model: '' }
    applyVendorSelection(duplicate, 'deepseek', ['deepseek'])
    expect(duplicate.name).toBe('deepseek-2')

    const custom = { name: 'openai', provider_type: 'openai_compatible', base_url: 'https://api.openai.com/v1', model: 'gpt-5.4' }
    applyVendorSelection(custom, 'custom', ['openai'])
    expect(custom).toEqual({ name: 'custom', provider_type: 'openai_compatible', base_url: '', model: '' })
  })
})
