<script setup>
import { ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import CallAnalysesAPI from 'dashboard/api/callAnalyses';
import Button from 'dashboard/components-next/button/Button.vue';

// Revisión humana de un análisis: el supervisor deja lo que considera correcto. No cambia el
// análisis; alimenta el reporte de calibración (qué tanto coincide la IA con el criterio humano).
const props = defineProps({
  detail: { type: Object, required: true },
});
const emit = defineEmits(['saved']);

const { t } = useI18n();

const ROLES = ['setter', 'asesor'];
const CONVERSATION_TYPES = [
  'prospeccion_inicial',
  'seguimiento_pre_cita',
  'confirmacion_cita',
  'post_visita',
  'reactivacion',
];
const OUTCOME_TYPES = [
  'cita',
  'seguimiento',
  'accion_sin_fecha',
  'solo_informacion',
  'sin_avance',
];
const INTENT_LEVELS = ['alta', 'media', 'baja'];

const isSaving = ref(false);
const form = ref({});

const humanize = value =>
  String(value)
    .replaceAll('_', ' ')
    .replace(/^./, c => c.toUpperCase());

// Prellenado con la revisión previa o, si no hay, con lo que dijo la IA — el revisor solo cambia
// lo que no está de acuerdo. Etapa vacía = "no aplica".
const buildForm = detail => {
  const source = detail.review || detail;
  const llmStages = detail.scorecard?.stage_scores || {};
  const reviewStages = detail.review?.stage_scores;
  const stageScores = {};
  (detail.stage_keys || []).forEach(stage => {
    const value = reviewStages ? reviewStages[stage] : llmStages[stage];
    stageScores[stage] = value ?? '';
  });
  return {
    role: source.role || '',
    conversation_type: source.conversation_type || '',
    outcome_type: source.outcome_type || '',
    intent_level: source.intent_level || '',
    notes: detail.review?.notes || '',
    stage_scores: stageScores,
  };
};

watch(
  () => props.detail,
  detail => {
    form.value = buildForm(detail);
  },
  { immediate: true }
);

const save = async () => {
  isSaving.value = true;
  try {
    const response = await CallAnalysesAPI.saveReview(
      props.detail.id,
      form.value
    );
    useAlert(t('CALL_ANALYSIS_DETAIL.REVIEW.SAVED'));
    emit('saved', response.data);
  } catch (error) {
    useAlert(t('CALL_ANALYSIS_DETAIL.REVIEW.ERROR'));
  } finally {
    isSaving.value = false;
  }
};

const selects = [
  { key: 'role', options: ROLES },
  { key: 'conversation_type', options: CONVERSATION_TYPES },
  { key: 'outcome_type', options: OUTCOME_TYPES },
  { key: 'intent_level', options: INTENT_LEVELS },
];
</script>

<template>
  <div class="flex flex-col gap-3">
    <p class="text-xs text-n-slate-11 m-0">
      {{ t('CALL_ANALYSIS_DETAIL.REVIEW.DESCRIPTION') }}
    </p>
    <p v-if="detail.review" class="text-xs text-n-slate-11 m-0">
      {{
        t('CALL_ANALYSIS_DETAIL.REVIEW.LAST_REVIEW', {
          name: detail.review.reviewer_name || '—',
          date: new Date(detail.review.updated_at).toLocaleString(),
        })
      }}
    </p>
    <div class="grid grid-cols-2 gap-3">
      <div
        v-for="field in selects"
        :key="field.key"
        class="flex flex-col gap-1"
      >
        <label class="text-xs text-n-slate-11">
          {{
            t(`CALL_ANALYSIS_DETAIL.REVIEW.FIELDS.${field.key.toUpperCase()}`)
          }}
          <span
            v-if="detail[field.key] && detail[field.key] !== form[field.key]"
            class="text-n-amber-11"
          >
            ({{ t('CALL_ANALYSIS_DETAIL.REVIEW.AI_SAID') }}:
            {{ humanize(detail[field.key]) }})
          </span>
        </label>
        <select v-model="form[field.key]" class="!mb-0 !h-8 text-sm">
          <option value="">—</option>
          <option v-for="option in field.options" :key="option" :value="option">
            {{ humanize(option) }}
          </option>
        </select>
      </div>
    </div>
    <div v-if="detail.stage_keys?.length" class="flex flex-col gap-1">
      <span class="text-xs text-n-slate-11">
        {{ t('CALL_ANALYSIS_DETAIL.REVIEW.STAGES_HINT') }}
      </span>
      <div class="grid grid-cols-3 gap-2">
        <label
          v-for="stage in detail.stage_keys"
          :key="stage"
          class="flex flex-col gap-1 text-xs text-n-slate-11"
        >
          {{ humanize(stage) }}
          <input
            v-model="form.stage_scores[stage]"
            type="number"
            min="0"
            max="100"
            class="!mb-0 !h-8 text-sm"
            :placeholder="t('CALL_ANALYSIS_DETAIL.NOT_APPLICABLE')"
          />
        </label>
      </div>
    </div>
    <label class="flex flex-col gap-1 text-xs text-n-slate-11">
      {{ t('CALL_ANALYSIS_DETAIL.REVIEW.NOTES') }}
      <textarea v-model="form.notes" rows="2" class="!mb-0 text-sm" />
    </label>
    <div>
      <Button
        size="sm"
        :is-loading="isSaving"
        :label="t('CALL_ANALYSIS_DETAIL.REVIEW.SAVE')"
        @click="save"
      />
    </div>
  </div>
</template>
