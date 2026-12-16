<template>
  <main v-if="first||waiting" style="max-width:740px;margin:10vh auto"><RunMode :first="first" :revoked="revoked"/></main>
 <RouterView v-else/>
</template>

<script setup lang="ts">
import RunMode from '@/components/RunMode.vue'
import {desktopToken} from '@/relay'
const first=sessionStorage.getItem('qt.mode')==='choose'&&!!desktopToken()
const revoked=sessionStorage.getItem('qt.revoked')==='true'
const waiting=sessionStorage.getItem('qt.waiting')==='true'

</script>
