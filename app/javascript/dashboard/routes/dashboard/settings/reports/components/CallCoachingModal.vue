<script setup>
import { ref } from 'vue';
import { useI18n } from 'vue-i18n';
import CallAnalysesAPI from 'dashboard/api/callAnalyses';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Spinner from 'shared/components/Spinner.vue';

// Resumen de coaching de un agente para el periodo filtrado (CallAnalysis::AgentCoachingService).
const { t } = useI18n();

const dialogRef = ref(null);
const isLoading = ref(false);
const agentName = ref('');
const result = ref(null);
const errorKey = ref(null);

const open = async ({ agentId, name, since, until }) => {
  agentName.value = name;
  result.value = null;
  errorKey.value = null;
  dialogRef.value?.open();
  isLoading.value = true;
  try {
    const response = await CallAnalysesAPI.getCoaching({
      agentId,
      since,
      until,
    });
    if (response.data.error) {
      errorKey.value = response.data.error.toUpperCase();
    } else {
      result.value = response.data;
    }
  } catch (error) {
    errorKey.value = 'MODEL_ERROR';
  } finally {
    isLoading.value = false;
  }
};

defineExpose({ open });
</script>

<template>
  <Dialog
    ref="dialogRef"
    :title="t('CALL_INTELLIGENCE_REPORTS.COACHING.TITLE', { name: agentName })"
    width="2xl"
    overflow-y-auto
    :show-cancel-button="false"
    :show-confirm-button="false"
  >
    <div v-if="isLoading" class="flex flex-col items-center gap-2 py-8">
      <Spinner />
      <span class="text-sm text-n-slate-11">
        {{ t('CALL_INTELLIGENCE_REPORTS.COACHING.LOADING') }}
      </span>
    </div>
    <p v-else-if="errorKey" class="text-sm text-n-slate-11 py-4">
      {{ t(`CALL_INTELLIGENCE_REPORTS.COACHING.ERRORS.${errorKey}`) }}
    </p>
    <div v-else-if="result" class="flex flex-col gap-4 text-sm">
      <p class="text-n-slate-11 m-0">
        {{
          t('CALL_INTELLIGENCE_REPORTS.COACHING.BASED_ON', {
            count: result.conversations,
          })
        }}
      </p>
      <p class="text-n-slate-12 m-0">{{ result.coaching?.summary }}</p>

      <div
        v-if="result.coaching?.focus_next_week"
        class="p-3 rounded-lg bg-n-teal-3 text-n-teal-11"
      >
        <span class="font-medium">
          {{ t('CALL_INTELLIGENCE_REPORTS.COACHING.FOCUS') }}:
        </span>
        {{ result.coaching.focus_next_week }}
      </div>

      <div v-if="result.coaching?.strengths?.length">
        <h4 class="text-sm font-semibold text-n-slate-12 mb-2">
          {{ t('CALL_INTELLIGENCE_REPORTS.COACHING.STRENGTHS') }}
        </h4>
        <ul class="flex flex-col gap-1 pl-4 list-disc">
          <li v-for="(item, index) in result.coaching.strengths" :key="index">
            <span class="font-medium">{{ item.title }}</span>
            <span v-if="item.evidence" class="text-n-slate-11">
              — {{ item.evidence }}
            </span>
          </li>
        </ul>
      </div>

      <div v-if="result.coaching?.improvements?.length">
        <h4 class="text-sm font-semibold text-n-slate-12 mb-2">
          {{ t('CALL_INTELLIGENCE_REPORTS.COACHING.IMPROVEMENTS') }}
        </h4>
        <ul class="flex flex-col gap-2">
          <li
            v-for="(item, index) in result.coaching.improvements"
            :key="index"
            class="p-2 rounded-lg bg-n-alpha-1"
          >
            <div class="font-medium text-n-slate-12">{{ item.title }}</div>
            <div v-if="item.why" class="text-n-slate-11">{{ item.why }}</div>
            <div v-if="item.how" class="text-n-slate-12">{{ item.how }}</div>
            <div v-if="item.example_phrase" class="italic text-n-slate-11">
              {{
                t('CALL_ANALYSIS_DETAIL.QUOTE', { text: item.example_phrase })
              }}
            </div>
          </li>
        </ul>
      </div>
    </div>
  </Dialog>
</template>
