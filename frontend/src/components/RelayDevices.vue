<template>
<section v-if="devices.length" class="paper-card panel">
 <h3>已授权的中转电脑</h3>
 <div v-for="d in devices" :key="d.slot" class="device">
  <b>{{d.name}}</b><time>{{new Date(d.seen*1000).toLocaleString()}}</time>
  <el-button text type="danger" @click="revoke(d)">撤销授权</el-button>
 </div>
</section>
</template>
<script setup lang="ts">
import {ref,onMounted} from 'vue'
import {ElMessageBox} from 'element-plus'
import {httpGet,httpPost} from '@/api/http'
type Device={slot:number;name:string;seen:number}
const devices=ref<Device[]>([])
const url='/api/v1/admin/relay/devices'
async function load(){devices.value=await httpGet(url)}
async function revoke(d:Device){
 if(!await ElMessageBox.confirm('电脑下次连接时将停止同步和模型调用，未上传的数据会保留在这台电脑。','撤销 '+d.name+' 的授权？',{confirmButtonText:'撤销授权',cancelButtonText:'取消',type:'warning'}).then(()=>true,()=>false))return
 await httpPost(url,{slot:d.slot});await load()
}
onMounted(()=>load().catch(()=>{}))
</script>
<style scoped>.device{display:flex;align-items:center;gap:20px;flex-wrap:wrap}.device time{color:var(--text-secondary);margin-right:auto}</style>
