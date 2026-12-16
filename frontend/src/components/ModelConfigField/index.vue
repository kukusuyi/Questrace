<template>
  <div class="model-field">
    <el-form-item :label="kind === 'ocr' ? '视觉模型' : '模型名称'">
      <div class="model-picker">
        <el-select :model-value="modelValue" filterable allow-create default-first-option placeholder="选择或手动输入模型名称" @update:model-value="$emit('update:modelValue',$event)">
          <el-option v-for="m in choices" :key="m" :label="m" :value="m" />
        </el-select>
        <el-button :loading="loading" @click="load">{{ error ? '重试请求列表' : '请求模型列表' }}</el-button>
      </div>
    </el-form-item>
    <p v-if="error" role="alert" class="error">{{ error }}</p>
    <p v-else-if="loaded" role="status" class="meta-text">{{ models.length ? `连接成功，已获取 ${models.length} 个模型，可选择或手动输入。` : '服务未返回模型，可选择预设或手动输入模型名称。' }}</p>
    <p v-else class="meta-text">{{ kind === 'ocr' ? '可请求模型列表后选择，也可手动输入服务商模型 ID；图片识别需选择支持图片输入的模型。' : '可直接选择厂商预设模型，也可请求模型列表或手动输入模型 ID。' }}</p>
  </div>
</template>
<script setup lang="ts">
import {computed,ref,watch} from 'vue'
import {httpPost} from '@/api/http'
import {getErrorMessage} from '@/utils/error'
const props=defineProps<{kind:'ocr'|'analysis';modelValue:string;config:Record<string,string>;savedName?:string;presets?:readonly string[]}>()
defineEmits<{'update:modelValue':[value:string]}>()
const models=ref<string[]>([]),loading=ref(false),loaded=ref(false),error=ref('')
let sequence=0
const choices=computed(()=>Array.from(new Set([...(props.presets??[]),...models.value,props.modelValue].filter(Boolean))))
watch(()=>[props.config.api_key,props.config.base_url,props.config.provider_type,props.presets],()=>{sequence++;loading.value=false;loaded.value=false;models.value=[];error.value=''})
async function load(){const request=++sequence;loading.value=true;error.value='';try{const result=await httpPost<{models:string[]}>('/api/v1/admin/settings/models',{kind:props.kind,saved_name:props.savedName,config:props.config});if(request===sequence){models.value=result.models;loaded.value=true}}catch(e){if(request===sequence)error.value=`${getErrorMessage(e,'请求模型列表失败')}，可直接选择预设或手动输入模型名称`}finally{if(request===sequence)loading.value=false}}
</script>
<style scoped>.model-field{margin-top:12px}.model-field .el-form-item{margin-top:16px}.model-picker{display:flex;gap:8px;align-items:center;flex-wrap:wrap;width:100%}.model-picker .el-select{flex:1 1 240px;min-width:0}.error{color:var(--accent)}.meta-text{font-size:14px}</style>
