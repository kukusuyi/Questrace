import { createRouter, createWebHistory } from 'vue-router'

import { afterLogin } from './navigation'
import { settingsPageEnabled } from '@/config/features'
import ReviewPage from '@/pages/ReviewPage.vue'
import SetupPage from '@/pages/SetupPage.vue'
import AuthPage from '@/pages/AuthPage.vue'
import MainLayout from '@/layouts/MainLayout.vue'
import StudyBankPage from '@/pages/StudyBankPage.vue'
const StudyImportPage=()=>import('@/pages/StudyImportPage.vue')
import StudyPracticePage from '@/pages/StudyPracticePage.vue'
import StudyAttemptPage from '@/pages/StudyAttemptPage.vue'
import StudyReportPage from '@/pages/StudyReportPage.vue'
import QuestionAiReviewPage from '@/pages/QuestionAiReviewPage.vue'
import QuestionCreatePage from '@/pages/QuestionCreatePage.vue'
import QuestionDetailPage from '@/pages/QuestionDetailPage.vue'
import QuestionEditPage from '@/pages/QuestionEditPage.vue'
import QuestionListPage from '@/pages/QuestionListPage.vue'
import QuestionUploadPage from '@/pages/QuestionUploadPage.vue'
import SettingsPage from '@/pages/SettingsPage.vue'
import SimilarQuestionPage from '@/pages/SimilarQuestionPage.vue'
import TagManagePage from '@/pages/TagManagePage.vue'

import { ElMessageBox } from 'element-plus'
import { useDraftStore } from '@/stores/draft.store'
import { getAuthToken } from '@/utils/auth'

const router = createRouter({
  history: createWebHistory(),
  scrollBehavior:(_to,_from,saved)=>saved||{top:0},
  routes: [
 {path:"/setup",component:SetupPage,meta:{public:true,title:"首次启动"}},
    {
      path: '/auth',
      name: 'auth',
      component: AuthPage,
      meta: { title: '登录 / 注册', public: true },
    },
    {
      path: '/',
      component: MainLayout,
      meta: { requiresAuth: true },
      redirect: '/dashboard',
      children: [
 {path:'bank',component:StudyBankPage,meta:{title:'我的题库'}},
 {path:'bank/import',component:StudyImportPage,meta:{title:'导入学习资料'}},
 {path:'practice',component:StudyPracticePage,meta:{title:'练习'}},
 {path:'practice/:id',component:StudyAttemptPage,meta:{title:'答题工作区'}},
 {path:'reports',component:StudyReportPage,meta:{title:'学习报告'}},
 {path:'reviews',component:ReviewPage,meta:{title:'复习'}},
        {
          path: 'dashboard',
          name: 'dashboard',
          component: StudyReportPage,
          meta: { title: '学习首页' },
        },
        {
          path: 'questions',
          name: 'questions',
          component: QuestionListPage,
          meta: { title: '错题列表' },
        },
        {
          path: 'questions/create',
          name: 'question-create',
          component: QuestionCreatePage,
          meta: { title: '新增错题' },
        },
        {
          path: 'questions/upload',
          name: 'question-upload',
          component: QuestionUploadPage,
          meta: { title: '图片上传' },
        },
        {
          path: 'questions/ai-review',
          name: 'question-ai-review',
          component: QuestionAiReviewPage,
          meta: { title: 'AI 分析确认' },
        },
        {
          path: 'questions/:id',
          name: 'question-detail',
          component: QuestionDetailPage,
          meta: { title: '错题详情' },
        },
        {
          path: 'questions/:id/edit',
          name: 'question-edit',
          component: QuestionEditPage,
          meta: { title: '编辑错题' },
        },
        {
          path: 'questions/:id/similar',
          name: 'question-similar',
          component: SimilarQuestionPage,
          meta: { title: '相似题' },
        },
        {
          path: 'tags',
          name: 'tags',
          component: TagManagePage,
          meta: { title: '标签管理' },
        },
        {
          path: 'settings',
          name: 'settings',
          component: SettingsPage,
          meta: { title: '设置' },
        },
      ],
    },
  ],
})

router.beforeEach(async (to,from) => {
 const editors=['/questions/create','/questions/upload','/questions/ai-review']
 const draft=useDraftStore()
 if(editors.includes(from.path)&&!editors.includes(to.path)&&draft.currentDraft&&(draft.currentDraft.question_json.question_core||draft.currentDraft.source_image_id)){
  try{await ElMessageBox.confirm('离开后可从学习概览继续整理。','保留这份草稿？',{confirmButtonText:'保留并离开',cancelButtonText:'放弃草稿',distinguishCancelAndClose:true})}
  catch(action){if(action==='cancel')draft.resetDraft();else return false}
 }

 try { const res=await fetch("/api/v1/system/status"); const body=await res.json(); if(body.data?.setup_required && to.path!=="/setup") return "/setup"; if(!body.data?.setup_required && to.path==="/setup") return "/auth" } catch { /* normal API errors remain visible */ }
  const token = getAuthToken()
  const isPublic = Boolean(to.meta.public)

  if (!isPublic && !token) {
    return {
      path: '/auth',
      query: {
        redirect: to.fullPath,
      },
    }
  }

  if (to.path === '/auth' && token) {
    return afterLogin(router, to.query.redirect)
  }

  if (to.path === '/settings' && !settingsPageEnabled) {
    return '/dashboard'
  }

  return true
})

router.afterEach((to) => {
  document.title = `${to.meta.title ? `${String(to.meta.title)} · ` : ""}题迹 Questrace`;
});

export default router
