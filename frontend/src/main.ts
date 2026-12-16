// Imported first: it copies pre-rename storage keys before any module reads them.
import './utils/storage-migration'

import ElementPlus from 'element-plus'
import 'element-plus/dist/index.css'
import 'element-plus/theme-chalk/dark/css-vars.css'
import { initAppearance } from './theme/appearance'
import 'katex/dist/katex.min.css'
import { createPinia } from 'pinia'
import { createApp } from 'vue'

import App from './App.vue'
import router from './router'
import './assets/styles/index.css'

initAppearance()
const app = createApp(App)

import {initializeMode} from './relay'
import { useAuthStore } from './stores/auth.store'
import { getAuthToken } from './utils/auth'
async function mount(){
 await initializeMode().catch(()=>{})
 app.use(createPinia())
 // Authentication is shared across tabs, but each tab has its own editor and drafts.
 const auth = useAuthStore()
 window.addEventListener('storage', event => {
   if (event.storageArea === localStorage && auth.token !== getAuthToken()) window.location.reload()
 })
app.use(router)
app.use(ElementPlus)
app.mount('#app')
}
void mount()
