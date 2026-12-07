<script setup>
import { ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import CallAnalysesAPI from 'dashboard/api/callAnalyses';
import { useAccount } from 'dashboard/composables/useAccount';
import Spinner from 'shared/components/Spinner.vue';

// Leads nuevos de Zoho (últimas 72 h) que siguen sin ninguna llamada. En vivo: un lead sale en
// cuanto se le llama. Desde las 9:00 cada uno tiene además una tarea en Zoho (lun-sáb), y a las 24 h
// una nota privada para el asesor.
const props = defineProps({
  agentId: { type: [String, Number], default: '' },
});

const { t } = useI18n();
const { accountScopedUrl } = useAccount();
const isLoading = ref(false);
const rows = ref([]);

const fetchLeads = async () => {
  isLoading.value = true;
  try {
    const response = await CallAnalysesAPI.getPendingLeadCalls({
      agentId: props.agentId || undefined,
    });
    rows.value = response.data;
  } catch (error) {
    rows.value = [];
  } finally {
    isLoading.value = false;
  }
};

watch(() => props.agentId, fetchLeads, { immediate: true });

const arrivedLabel = timestamp =>
  new Date(timestamp * 1000).toLocaleString('es-MX', {
    timeZone: 'America/Mexico_City',
    day: '2-digit',
    month: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  });

const conversationLink = id => accountScopedUrl(`conversations/${id}`);
</script>

<template>
  <div
    class="p-5 rounded-xl shadow outline-1 outline outline-n-container bg-n-solid-2 mb-6"
  >
    <h3 class="text-base font-semibold text-n-slate-12 mt-0 mb-1">
      {{ t('CALL_INTELLIGENCE_REPORTS.PENDING_LEADS.TITLE') }}
      <span v-if="rows.length" class="text-n-slate-11 font-normal">
        ({{ rows.length }})
      </span>
    </h3>
    <p class="text-sm text-n-slate-11 mb-4">
      {{ t('CALL_INTELLIGENCE_REPORTS.PENDING_LEADS.DESCRIPTION') }}
    </p>
    <div v-if="isLoading" class="flex justify-center py-4">
      <Spinner />
    </div>
    <div
      v-else-if="!rows.length"
      class="text-sm text-n-slate-11 py-4 text-center"
    >
      {{ t('CALL_INTELLIGENCE_REPORTS.PENDING_LEADS.EMPTY') }}
    </div>
    <table v-else class="woot-table w-full">
      <thead>
        <tr>
          <th>{{ t('CALL_INTELLIGENCE_REPORTS.PENDING_LEADS.LEAD') }}</th>
          <th>{{ t('CALL_INTELLIGENCE_REPORTS.RECENT_CALLS.AGENT') }}</th>
          <th>{{ t('CALL_INTELLIGENCE_REPORTS.PENDING_LEADS.ARRIVED') }}</th>
          <th>{{ t('CALL_INTELLIGENCE_REPORTS.PENDING_LEADS.WAITING') }}</th>
          <th>{{ t('CALL_INTELLIGENCE_REPORTS.PENDING_LEADS.FOLLOW_UP') }}</th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="row in rows" :key="row.conversation_id">
          <td>
            <a
              :href="conversationLink(row.conversation_id)"
              class="text-n-blue-11 hover:underline"
            >
              {{ row.contact_name }}
            </a>
            <div class="text-xs text-n-slate-11">{{ row.phone_number }}</div>
          </td>
          <td>{{ row.assignee_name || '—' }}</td>
          <td>
            {{ arrivedLabel(row.arrived_at) }}
            <span v-if="row.overnight" class="text-xs text-n-slate-11">
              · {{ t('CALL_INTELLIGENCE_REPORTS.PENDING_LEADS.OVERNIGHT') }}
            </span>
          </td>
          <td :class="row.age_hours >= 24 ? 'text-n-ruby-11 font-medium' : ''">
            {{
              t('CALL_INTELLIGENCE_REPORTS.PENDING_LEADS.HOURS', {
                hours: row.age_hours,
              })
            }}
          </td>
          <td class="text-xs text-n-slate-11">
            <div v-if="row.zoho_task_at">
              {{ t('CALL_INTELLIGENCE_REPORTS.PENDING_LEADS.ZOHO_TASK') }}
            </div>
            <div v-if="row.alert_24h_at">
              {{ t('CALL_INTELLIGENCE_REPORTS.PENDING_LEADS.NOTE_24H') }}
            </div>
            <span v-if="!row.zoho_task_at && !row.alert_24h_at">—</span>
          </td>
        </tr>
      </tbody>
    </table>
  </div>
</template>
