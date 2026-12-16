<template>
<section class="paper-card run-mode">
 <h2>{{ first ? '选择运行模式' : connecting ? '连接云端' : isRelay ? '中转模式' : '独立云端' }}</h2>
 <el-alert v-if="error" type="error" role="alert" :title="error" @close="error=''"/>
 <SyncProgress v-if="!info && isRelay && !revoked" :value="{phase:'connect'}"/>
 <template v-if="info">
  <div v-if="first && !connecting" class="choices">
   <button :disabled="busy" @click="change('independent')"><el-icon><Monitor/></el-icon><b>独立云端</b><span>数据保存在这台电脑</span><strong>创建本地管理员 →</strong></button>
   <button :disabled="busy" @click="connecting=true"><el-icon><Connection/></el-icon><b>中转模式</b><span>同步已有云端的数据</span><strong>连接云端 →</strong></button>
  </div>
  <template v-else-if="!connecting">
   <p v-if="info.url">{{info.url}}</p>
   <p v-if="info.recovering && revoked" role="alert">设备授权已撤销</p>
   <SyncProgress v-else-if="info.recovering" :value="info.progress?.phase && info.progress.phase!=='idle' ? info.progress : {phase:'pull'}"/>
   <template v-if="isRelay && !info.recovering">
    <p v-if="info.pair_code">手机配对码　<code>{{info.pair_code.match(/.{4}/g)?.join(' ')}}</code></p>
    <SyncProgress :value="progress"/>
    <template v-if="syncState">
     <p role="status">{{ syncState.online ? '已连接':syncing?'连接中':'云端离线' }}　待上传 {{syncState.pending}}　待下载 {{syncState.missing}}　冲突 {{syncState.conflicts}}</p>
     <p v-if="syncState.last">最近同步　{{new Date(syncState.last*1000).toLocaleString()}}</p>
     <el-alert v-if="!syncState.models_unlocked" type="warning" title="模型已锁定，重新登录后可用" :closable="false"/>
    </template>
    <div class="sync-actions">
    <el-button :loading="syncing" @click="sync">{{syncing ? '同步中' : '立即同步'}}</el-button>
    <el-button v-if="localOffer || verifyLocal" type="primary" :disabled="importing || busy" @click="confirmLocalImport">导入本地数据</el-button>
    <el-button @click="archive">导出保留的副本</el-button>
    </div>
    <p v-if="info.local_error" role="alert">{{ info.local_error }}</p>
    <article v-for="c in conflicts" :key="c.op">
     <h4>{{ c.kind }} #{{c.key}}</h4>
     <div class="comparison"><details v-for="side in ['local','remote']" :key="side"><summary>{{side==='local'?'本地版本':'云端版本'}}</summary><pre>{{JSON.stringify(c[side],null,2)}}</pre></details></div>
     <el-button @click="resolve(c.op,'local')">使用本地</el-button>
     <el-button @click="resolve(c.op,'remote')">使用云端</el-button>
     <el-button @click="resolve(c.op,'both')">使用云端并保留本地副本</el-button>
    </article>
   </template>
   <div v-if="info.admin||info.recovering" class="actions">
    <el-button v-if="!info.recovering||revoked" :type="isRelay ? 'default' : 'primary'" :disabled="importing || busy" @click="connecting=true">{{isRelay?'重新连接云端':'切换到中转模式'}}</el-button>
    <el-button v-if="isRelay" :disabled="importing" :loading="busy" @click="change('independent')">切换到独立云端</el-button>
   </div>
  </template>
  <el-form v-else label-position="top" @submit.prevent="change('relay')">
   <el-form-item label="云端地址"><el-input v-model="form.url" placeholder="https://example.com" required/></el-form-item>
   <el-form-item label="云端管理员"><el-input v-model="form.username" autocomplete="username" required/></el-form-item>
   <el-form-item label="密码"><el-input v-model="form.password" type="password" autocomplete="current-password" required/></el-form-item>
   <SyncProgress v-if="busy" :value="{phase:'connect'}"/>
   <el-button :disabled="busy" @click="connecting=false;form.password=''">返回</el-button>
   <el-button type="primary" native-type="submit" :loading="busy">授权并同步</el-button>
  </el-form>
 </template>
</section>
</template>
<script setup lang="ts">
import {ref,reactive,onMounted,onUnmounted,watch} from 'vue'
import {Monitor,Connection} from '@element-plus/icons-vue'
import {ElMessageBox} from 'element-plus'
import {httpGet,httpPost} from '@/api/http'
import {isRelay,syncState,refreshSync,syncing,progress,importing,type SyncProgress as Progress} from '@/relay'
import {confirmLocalImport,localOffer,verifyLocal} from '@/localImport'
import SyncProgress from '@/components/SyncProgress.vue'
const props=defineProps<{first?:boolean;revoked?:boolean}>()
const info=ref<{admin:boolean;pending?:number;url?:string;pair_code?:string;recovering:boolean;progress?:Progress;local_error?:string;revoked?:boolean}>()
const form=reactive({url:'',username:'',password:''})
const busy=ref(false),connecting=ref(false),error=ref(''),conflicts=ref<Record<string,any>[]>([])
let timer:number|undefined, stopped=false
const endpoint='/api/v1/desktop/mode'
async function reload(){
 try{
  info.value=await httpGet(endpoint)
  if(info.value?.recovering)error.value=''
  if(sessionStorage.getItem('qt.waiting')==='true'&&(!info.value?.recovering||(!props.revoked&&info.value.revoked))){location.replace('/auth');return}
  if(!connecting.value)form.url=info.value?.url||''
  if(info.value?.recovering && !props.revoked){
   if(!stopped)timer=window.setTimeout(reload,600)
  }else if(isRelay.value&&!props.revoked){await refreshSync();await loadConflicts()}
 }catch(e){
  error.value=(e as Error).message
  if(!stopped && sessionStorage.getItem('qt.waiting')==='true')timer=window.setTimeout(reload,2000)
 }
}
async function change(mode:string){
 const pending=props.first?0:(await httpGet<{pending?:number}>(endpoint)).pending||0
 if(!props.first){
  const message=(pending?`将暂停同步，保留 `+pending+' 条待处理记录。':'')+'当前数据会保留。切换后将重启桌面程序。'
  if(!await ElMessageBox.confirm(message,'切换运行模式',{confirmButtonText:'切换并重启',cancelButtonText:'取消'}).then(()=>true,()=>false))return
 }
 busy.value=true;error.value=''
 try{await httpPost(endpoint,{mode,...(mode==='relay'?form:{}),confirm:pending>0},{timeout:120000})}
 catch(e){error.value=(e as Error).message;busy.value=false}
 finally{form.password=''}
}
async function loadConflicts(){conflicts.value=await httpGet('/api/v1/relay/conflicts')}
async function sync(){
 error.value=''
 try{await refreshSync(true);await loadConflicts()}catch(e){error.value=(e as Error).message}
}
async function resolve(op:string,choice:string){
 if(choice!=='both'&&!await ElMessageBox.confirm('选定版本将覆盖另一个版本。','确认处理冲突',{confirmButtonText:'确认覆盖',cancelButtonText:'取消'}).then(()=>true,()=>false))return
 await httpPost('/api/v1/relay/conflicts',{op,choice});await sync()
}
async function archive(){
 const data=await httpGet('/api/v1/relay/archive')
 const a=document.createElement('a');a.href=URL.createObjectURL(new Blob([JSON.stringify(data,null,2)],{type:'application/json'}));a.download='题迹-冲突副本.json';a.click();URL.revokeObjectURL(a.href)
}
watch(()=>syncState.value?.conflicts,()=>{if(!props.revoked)void loadConflicts()})
onMounted(reload)
onUnmounted(()=>{stopped=true;clearTimeout(timer)})
</script>
<style scoped>
.run-mode{padding:28px;max-width:760px}
h2{margin-top:0}
.sync-actions,.actions{display:flex;flex-wrap:wrap;gap:12px}
.sync-actions{margin-top:18px}
.sync-actions .el-button,.actions .el-button{margin:0}
.choices,.comparison{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:18px}.choices button{display:grid;gap:14px;text-align:left;background:var(--app-bg);color:inherit;padding:28px;border:1px solid var(--line);border-radius:16px;cursor:pointer}.choices button:hover,.choices button:focus-visible{border-color:var(--primary);background:var(--primary-soft)}.choices b{font-size:20px}.choices strong,.choices i{color:var(--primary)}.choices i{font-size:32px}.choices span,p{color:var(--text-secondary)}.actions,article{margin-top:24px;border-top:1px solid var(--line);padding-top:20px}code{font-size:20px;color:var(--text-primary);font-weight:600}pre{white-space:pre-wrap;overflow-wrap:anywhere;max-height:240px;overflow:auto}.comparison{margin-bottom:16px}
</style>
