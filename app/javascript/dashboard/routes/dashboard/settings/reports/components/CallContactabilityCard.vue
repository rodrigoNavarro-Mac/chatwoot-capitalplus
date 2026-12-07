<script setup>
import { ref, computed, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import CallAnalysesAPI from 'dashboard/api/callAnalyses';
import Spinner from 'shared/components/Spinner.vue';

// Contactabilidad: de cada intento de llamada, cuántos terminaron en conversación real, por hora y
// día (hora de CDMX). Sirve para decidir cuándo concentrar las llamadas.
const props = defineProps({
  since: { type: String, default: '' },
  until: { type: String, default: '' },
  agentId: { type: [String, Number], default: '' },
  inboxId: { type: [String, Number], default: '' },
});

const { t } = useI18n();
const isLoading = ref(false);
const data = ref(null);

const fetchData = async () => {
  if (!props.since || !props.until) return;
  isLoading.value = true;
  try {
    const response = await CallAnalysesAPI.getContactability({
      since: props.since,
      until: props.until,
      agentId: props.agentId || undefined,
      inboxId: props.inboxId || undefined,
    });
    data.value = response.data;
  } catch (error) {
    data.value = null;
  } finally {
    isLoading.value = false;
  }
};

watch(
  () => [props.since, props.until, props.agentId, props.inboxId],
  fetchData,
  {
    immediate: true,
  }
);

const overallRate = computed(() => {
  if (!data.value?.total_attempts) return null;
  return (
    Math.round(
      (data.value.total_conversations * 1000) / data.value.total_attempts
    ) / 10
  );
});

// Color por tasa relativa al promedio del periodo: arriba del promedio se resalta.
const barClass = rate =>
  overallRate.value != null && rate >= overallRate.value
    ? 'bg-n-teal-9'
    : 'bg-n-slate-8';

const sections = computed(() => [
  {
    key: 'hour',
    title: t('CALL_INTELLIGENCE_REPORTS.CONTACTABILITY.BY_HOUR'),
    rows: (data.value?.by_hour || []).map(row => ({
      ...row,
      label: t('CALL_INTELLIGENCE_REPORTS.CONTACTABILITY.HOUR_LABEL', {
        hour: row.bucket,
      }),
    })),
  },
  {
    key: 'weekday',
    title: t('CALL_INTELLIGENCE_REPORTS.CONTACTABILITY.BY_WEEKDAY'),
    rows: (data.value?.by_weekday || []).map(row => ({
      ...row,
      label: t(
        `CALL_INTELLIGENCE_REPORTS.CONTACTABILITY.WEEKDAYS.${row.bucket.toUpperCase()}`
      ),
    })),
  },
]);
</script>

<template>
  <div
    class="p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 mb-6"
  >
    <h3 class="text-base font-semibold text-n-slate-12 mt-0 mb-1">
      {{ t('CALL_INTELLIGENCE_REPORTS.CONTACTABILITY.TITLE') }}
    </h3>
    <p class="text-sm text-n-slate-11 mb-4">
      {{ t('CALL_INTELLIGENCE_REPORTS.CONTACTABILITY.DESCRIPTION') }}
    </p>
    <div v-if="isLoading" class="flex justify-center py-4">
      <Spinner />
    </div>
    <div
      v-else-if="!data?.total_attempts"
      class="text-sm text-n-slate-11 py-4 text-center"
    >
      {{ t('CALL_INTELLIGENCE_REPORTS.CONTACTABILITY.EMPTY') }}
    </div>
    <div v-else class="flex flex-col gap-4 text-sm">
      <p class="m-0 text-n-slate-12">
        {{
          t('CALL_INTELLIGENCE_REPORTS.CONTACTABILITY.OVERALL', {
            rate: overallRate,
            conversations: data.total_conversations,
            attempts: data.total_attempts,
          })
        }}
      </p>
      <div class="grid grid-cols-1 md:grid-cols-2 gap-6">
        <div v-for="section in sections" :key="section.key">
          <h4 class="text-sm font-semibold text-n-slate-12 mb-2">
            {{ section.title }}
          </h4>
          <div class="flex flex-col gap-1">
            <div
              v-for="row in section.rows"
              :key="row.bucket"
              class="grid grid-cols-[3.5rem_1fr_7rem] items-center gap-2"
            >
              <span class="text-n-slate-11">{{ row.label }}</span>
              <div class="h-3 rounded bg-n-alpha-2 overflow-hidden">
                <div
                  class="h-3 rounded"
                  :class="barClass(row.rate)"
                  :style="{ width: `${row.rate}%` }"
                />
              </div>
              <span class="text-xs text-n-slate-11 text-right">
                {{
                  t('CALL_INTELLIGENCE_REPORTS.CONTACTABILITY.ROW', {
                    rate: row.rate,
                    attempts: row.attempts,
                  })
                }}
              </span>
            </div>
          </div>
        </div>
      </div>
    </div>
  </div>
</template>
