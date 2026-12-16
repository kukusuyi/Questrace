// @vitest-environment jsdom
import {mount,flushPromises} from '@vue/test-utils'
import {beforeEach,expect,it,vi} from 'vitest'
import Field from './index.vue'
import {httpPost} from '@/api/http'
vi.mock('@/api/http',()=>({httpPost:vi.fn()}))

const SelectStub={props:['modelValue','filterable','allowCreate','defaultFirstOption','placeholder','loading'],emits:['update:modelValue'],template:'<div class="select-stub"><slot/></div>'}
const stubs={
  ElButton:{template:'<button @click="$emit(\'click\')"><slot/></button>'},
  ElFormItem:{template:'<div class="form-item"><slot/></div>'},
  ElSelect:SelectStub,
  ElOption:{props:['label','value'],template:'<span class="option-stub">{{label}}</span>'},
}
function mountField(props:Record<string,unknown>={}){
  return mount(Field,{props:{kind:'analysis',modelValue:'',config:{api_key:'first',base_url:'https://example.com'},presets:['qwen3.6-flash','qwen3.6-plus'],...props},global:{stubs}})
}

beforeEach(()=>{vi.clearAllMocks()})

it('ignores stale catalog responses after credentials change',async()=>{
 let resolve!:(value:unknown)=>void
 vi.mocked(httpPost).mockImplementation(()=>new Promise(r=>{resolve=r}) as never)
 const wrapper=mountField({modelValue:'saved'})
 await wrapper.find('button').trigger('click')
 await wrapper.setProps({config:{api_key:'second',base_url:'https://example.com'}})
 resolve({models:['stale']});await flushPromises()
 expect(wrapper.text()).not.toContain('连接成功')
 expect(wrapper.emitted('update:modelValue')).toBeUndefined()
})

it('offers vendor presets immediately and lets the user pick or type a model',async()=>{
 const wrapper=mountField()
 expect(wrapper.text()).toContain('qwen3.6-flash')
 expect(wrapper.text()).toContain('qwen3.6-plus')
 const select=wrapper.findAllComponents(SelectStub)[0]
 await select.vm.$emit('update:modelValue','qwen3.6-plus')
 await select.vm.$emit('update:modelValue','custom-model-id')
 expect(wrapper.emitted('update:modelValue')).toEqual([['qwen3.6-plus'],['custom-model-id']])
})

it('merges fetched models with presets and keeps manual input available',async()=>{
 vi.mocked(httpPost).mockResolvedValue({models:['fetched-a','fetched-b','qwen3.6-flash']})
 const wrapper=mountField()
 await wrapper.find('button').trigger('click')
 await flushPromises()
 expect(httpPost).toHaveBeenCalledWith('/api/v1/admin/settings/models',{kind:'analysis',saved_name:undefined,config:{api_key:'first',base_url:'https://example.com'}})
 expect(wrapper.text()).toContain('连接成功')
 expect(wrapper.text()).toContain('fetched-a')
 expect(wrapper.text()).toContain('qwen3.6-plus')
 expect(wrapper.findAll('.option-stub').length).toBeGreaterThanOrEqual(4)
})

it('shows a failure hint and preserves manual input when the list request fails',async()=>{
 vi.mocked(httpPost).mockRejectedValue(new Error('服务暂不可用'))
 const wrapper=mountField({modelValue:'my-model'})
 await wrapper.find('button').trigger('click')
 await flushPromises()
 expect(wrapper.text()).toContain('服务暂不可用')
 expect(wrapper.text()).toContain('手动输入模型名称')
 expect(wrapper.text()).toContain('my-model')
})
