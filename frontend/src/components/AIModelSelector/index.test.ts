// @vitest-environment jsdom
import {flushPromises,mount} from '@vue/test-utils'
import {createPinia} from 'pinia'
import {defineComponent} from 'vue'
import {beforeEach,expect,it,vi} from 'vitest'
import Selector from './index.vue'
import {listAIChapters,listAIModelProviders,listAIProviderModels} from '@/api/ai.api'

vi.mock('@/api/ai.api',()=>({
  listAIChapters:vi.fn(),
  listAIModelProviders:vi.fn(),
  listAIProviderModels:vi.fn(),
}))

const SelectStub=defineComponent({
  props:{modelValue:[String,Number],loading:Boolean,disabled:Boolean,filterable:Boolean,placeholder:String},
  emits:['update:modelValue'],
  template:'<div class="select-stub"><slot/></div>',
})

function mountSelector(props:{initialProvider?:string;disabled?:boolean}={}){
  return mount(Selector,{
    props,
    global:{
      plugins:[createPinia()],
      stubs:{
        ElFormItem:{template:'<div class="form-item"><slot/></div>'},
        ElSelect:SelectStub,
        ElOption:{props:['label','value'],template:'<div class="option-stub">{{label}}</div>'},
        ElButton:{template:'<button><slot/></button>'},
      },
    },
  })
}

const providers=[{provider_name:'qwen',provider_type:'qwen',configured_model:'qwen3.6-flash'},{provider_name:'deepseek',provider_type:'deepseek',configured_model:''}]

beforeEach(()=>{
  vi.clearAllMocks()
  vi.mocked(listAIChapters).mockResolvedValue({list:[]})
})

it('loads providers first and fetches models only after the provider is chosen',async()=>{
  vi.mocked(listAIModelProviders).mockResolvedValue({list:providers})
  vi.mocked(listAIProviderModels).mockResolvedValue({provider_name:'deepseek',list:[{model_name:'deepseek-chat'}]})
  const wrapper=mountSelector()
  await flushPromises()

  expect(listAIModelProviders).toHaveBeenCalledTimes(1)
  expect(listAIProviderModels).not.toHaveBeenCalled()
  // Model select stays hidden until a provider is picked, so nobody can submit a model without a provider.
  expect(wrapper.findAllComponents(SelectStub)).toHaveLength(1)

  await wrapper.findAllComponents(SelectStub)[0].vm.$emit('update:modelValue','deepseek')
  await flushPromises()

  expect(listAIProviderModels).toHaveBeenCalledWith('deepseek')
  expect(wrapper.emitted('change')?.at(-1)).toEqual([null])
  expect(wrapper.findAllComponents(SelectStub)).toHaveLength(2)
})

it('emits the provider and model pair after the user picks a model',async()=>{
  vi.mocked(listAIModelProviders).mockResolvedValue({list:providers})
  vi.mocked(listAIProviderModels).mockResolvedValue({provider_name:'qwen',list:[{model_name:'qwen3.6-flash'},{model_name:'qwen3.8-flash'}]})
  const wrapper=mountSelector()
  await flushPromises()

  await wrapper.findAllComponents(SelectStub)[0].vm.$emit('update:modelValue','qwen')
  await flushPromises()
  await wrapper.findAllComponents(SelectStub)[1].vm.$emit('update:modelValue','qwen3.8-flash')
  await flushPromises()

  expect(wrapper.emitted('change')?.at(-1)).toEqual([{provider_name:'qwen',model_name:'qwen3.8-flash'}])
  expect(wrapper.findAllComponents(SelectStub)[1].props('modelValue')).toBe('qwen3.8-flash')
})

it('reuses the remembered provider but still asks the user for a model',async()=>{
  vi.mocked(listAIModelProviders).mockResolvedValue({list:providers})
  vi.mocked(listAIProviderModels).mockResolvedValue({provider_name:'qwen',list:[{model_name:'qwen3.6-flash'}]})
  const wrapper=mountSelector({initialProvider:'qwen'})
  await flushPromises()

  expect(listAIProviderModels).toHaveBeenCalledWith('qwen')
  const selects=wrapper.findAllComponents(SelectStub)
  expect(selects).toHaveLength(2)
  expect(selects[1].props('modelValue')).toBe('')
  expect(wrapper.emitted('change')?.every((event)=>event[0]===null)).toBe(true)
})

it('reports an empty provider catalog without requesting a model list',async()=>{
  vi.mocked(listAIModelProviders).mockResolvedValue({list:[]})
  const wrapper=mountSelector()
  await flushPromises()

  expect(wrapper.text()).toContain('尚未配置模型服务商')
  expect(listAIProviderModels).not.toHaveBeenCalled()
})

it('surfaces a model list that belongs to another provider',async()=>{
  vi.mocked(listAIModelProviders).mockResolvedValue({list:providers})
  vi.mocked(listAIProviderModels).mockResolvedValue({provider_name:'other',list:[{model_name:'x'}]})
  const wrapper=mountSelector()
  await flushPromises()

  await wrapper.findAllComponents(SelectStub)[0].vm.$emit('update:modelValue','qwen')
  await flushPromises()

  expect(wrapper.text()).toContain('模型列表与服务商不匹配')
  expect(wrapper.emitted('change')?.at(-1)).toEqual([null])
})

it('offers configured model and vendor presets while the model list is still loading',async()=>{
  vi.mocked(listAIModelProviders).mockResolvedValue({list:providers})
  let resolve!:(value:unknown)=>void
  vi.mocked(listAIProviderModels).mockImplementation(()=>new Promise(r=>{resolve=r}) as never)
  const wrapper=mountSelector({initialProvider:'qwen'})
  await flushPromises()

  expect(wrapper.text()).toContain('qwen3.6-flash')
  expect(wrapper.text()).toContain('qwen3.8-flash')
  await wrapper.findAllComponents(SelectStub)[1].vm.$emit('update:modelValue','manual-during-load')
  expect(wrapper.emitted('change')?.at(-1)).toEqual([{provider_name:'qwen',model_name:'manual-during-load'}])
  resolve({provider_name:'qwen',list:[]});await flushPromises()
})

it('keeps manual model selection available when the model list request fails',async()=>{
  vi.mocked(listAIModelProviders).mockResolvedValue({list:providers})
  vi.mocked(listAIProviderModels).mockRejectedValue(new Error('模型列表加载失败'))
  const wrapper=mountSelector()
  await flushPromises()

  await wrapper.findAllComponents(SelectStub)[0].vm.$emit('update:modelValue','qwen')
  await flushPromises()

  expect(wrapper.text()).toContain('模型列表加载失败')
  expect(wrapper.text()).toContain('手动输入')
  const modelSelect=wrapper.findAllComponents(SelectStub)[1]
  expect(modelSelect.props('disabled')).toBe(false)
  await modelSelect.vm.$emit('update:modelValue','custom-model-id')
  expect(wrapper.emitted('change')?.at(-1)).toEqual([{provider_name:'qwen',model_name:'custom-model-id'}])
})
