<script setup>
import { ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import CallAnalysesAPI from 'dashboard/api/callAnalyses';
import Button from 'dashboard/components-next/button/Button.vue';
import Spinner from 'shared/components/Spinner.vue';

// Cola sugerida para revisión humana: muestra variada de llamadas sin revisar (citas, intención
// alta, confianza baja, scores altos/bajos, buzones). Con ~25 revisiones la tarjeta de calibración
// ya dice dónde acierta y dónde falla la IA.
const props = defineProps({
  since: { type: String, default: '' },
  until: { type: String, default: '' },
  agentId: { type: [String, Number], default: '' },
});
const emit = defineEmits(['open']);

const { t } = useI18n();
const isLoading = ref(false);
const rows = ref([]);

const fetchQueue = async () => {
  if (!props.since || !props.until) return;
  isLoading.value = true;
  try {
    const response = await CallAnalysesAPI.getCalibrationQueue({
      since: props.since,
      until: props.until,
      agentId: props.agentId || undefined,
    });
    rows.value = response.data;
  } catch (error) {
    rows.value = [];
  } finally {
    isLoading.value = false;
  }
};

watch(() => [props.since, props.until, props.agentId], fetchQueue, {
  immediate: true,
});

defineExpose({ refresh: fetchQueue });
</script>

<template>
  <div
    class="p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 mb-6"
  >
    <h3 class="text-base font-semibold text-n-slate-12 mt-0 mb-1">
      {{ t('CALL_INTELLIGENCE_REPORTS.CALIBRATION_QUEUE.TITLE') }}
    </h3>
    <p class="text-sm text-n-slate-11 mb-4">
      {{ t('CALL_INTELLIGENCE_REPORTS.CALIBRATION_QUEUE.DESCRIPTION') }}
    </p>
    <div v-if="isLoading" class="flex justify-center py-4">
      <Spinner />
    </div>
    <div
      v-else-if="!rows.length"
      class="text-sm text-n-slate-11 py-4 text-center"
    >
      {{ t('CALL_INTELLIGENCE_REPORTS.CALIBRATION_QUEUE.EMPTY') }}
    </div>
    <table v-else class="woot-table w-full">
      <thead>
        <tr>
          <th>{{ t('CALL_INTELLIGENCE_REPORTS.RECENT_CALLS.CALL') }}</th>
          <th>{{ t('CALL_INTELLIGENCE_REPORTS.CALIBRATION_QUEUE.REASON') }}</th>
          <th>{{ t('CALL_INTELLIGENCE_REPORTS.RECENT_CALLS.AGENT') }}</th>
          <th>{{ t('CALL_INTELLIGENCE_REPORTS.RECENT_CALLS.SCORE') }}</th>
          <th />
        </tr>
      </thead>
      <tbody>
        <tr v-for="row in rows" :key="row.call_analysis_id">
          <td>
            {{
              t('CALL_INTELLIGENCE_REPORTS.CALIBRATION_QUEUE.CALL_LABEL', {
                id: row.call_analysis_id,
                seconds: row.duration_seconds ?? 0,
              })
            }}
          </td>
          <td>
            {{
              t(
                `CALL_INTELLIGENCE_REPORTS.CALIBRATION_QUEUE.BUCKETS.${row.bucket.toUpperCase()}`
              )
            }}
          </td>
          <td>{{ row.agent_name || '—' }}</td>
          <td>{{ row.total_score ?? '—' }}</td>
          <td>
            <Button
              size="sm"
              variant="outline"
              :label="t('CALL_INTELLIGENCE_REPORTS.CALIBRATION_QUEUE.REVIEW')"
              @click="emit('open', row.call_analysis_id)"
            />
          </td>
        </tr>
      </tbody>
    </table>
  </div>
</template>
