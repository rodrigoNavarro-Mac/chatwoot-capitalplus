<script setup>
import { computed, onMounted, onBeforeUnmount, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useStore, useMapGetter } from 'dashboard/composables/store';
import { useAlert } from 'dashboard/composables';
import DevelopmentsAPI from 'dashboard/api/captain/developments';
import Button from 'dashboard/components-next/button/Button.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Select from 'dashboard/components-next/select/Select.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import PageLayout from 'dashboard/components-next/captain/PageLayout.vue';
import SettingsHeader from 'dashboard/components-next/captain/pageComponents/settings/SettingsHeader.vue';
import DevelopmentForm from './DevelopmentForm.vue';

const { t } = useI18n();
const store = useStore();

const developments = ref([]);
const availableBots = ref([]);
const isFetching = ref(false);
const editing = ref(null);
const deleting = ref(null);
const newBotId = ref('');
const addDialog = ref(null);
const editDialog = ref(null);
const deleteDialog = ref(null);
const releasing = ref(null);
const releaseDialog = ref(null);
let pollTimer = null;

const assistants = useMapGetter('captainAssistants/getRecords');
const assistantOptions = computed(() => [
  { value: '', label: t('CAPTAIN.DEVELOPMENTS.NO_ASSISTANT') },
  ...assistants.value.map(a => ({ value: a.id, label: a.name })),
]);
const botOptions = computed(() =>
  availableBots.value.map(bot => ({
    value: bot.id,
    label: bot.desarrollo ? `${bot.desarrollo} (${bot.name})` : bot.name,
  }))
);

const SYNC_CLASSES = {
  synced: 'bg-n-teal-3 text-n-teal-11',
  pending: 'bg-n-slate-3 text-n-slate-11',
  failed: 'bg-n-ruby-3 text-n-ruby-11',
};

const showError = error =>
  useAlert(
    error?.response?.data?.message ||
      error?.response?.data?.error ||
      t('CAPTAIN.DEVELOPMENTS.API.ERROR')
  );

const replaceDevelopment = updated => {
  developments.value = developments.value.map(d =>
    d.id === updated.id ? updated : d
  );
};

const fetchDevelopments = async () => {
  const { data } = await DevelopmentsAPI.get();
  developments.value = data.payload;
};

// Mientras alguna ficha se esté sincronizando, refresca cada 5 s (máx. ~1 min).
const pollWhileSyncing = (attempts = 12) => {
  clearTimeout(pollTimer);
  if (!attempts) return;
  if (!developments.value.some(d => d.sync_status === 'pending')) return;
  pollTimer = setTimeout(async () => {
    await fetchDevelopments();
    pollWhileSyncing(attempts - 1);
  }, 5000);
};

const load = async () => {
  isFetching.value = true;
  try {
    await Promise.all([
      fetchDevelopments(),
      store.dispatch('captainAssistants/get'),
    ]);
  } catch (error) {
    showError(error);
  } finally {
    isFetching.value = false;
  }
};

const openAddDialog = async () => {
  const { data } = await DevelopmentsAPI.availableBots();
  availableBots.value = data.payload;
  newBotId.value = availableBots.value[0]?.id || '';
  addDialog.value.open();
};

const createDevelopment = async () => {
  if (!newBotId.value) return;
  try {
    const { data } = await DevelopmentsAPI.create({
      development: { agent_bot_id: newBotId.value },
    });
    developments.value = [...developments.value, data];
    addDialog.value.close();
    useAlert(t('CAPTAIN.DEVELOPMENTS.API.CREATE_SUCCESS'));
    pollWhileSyncing();
  } catch (error) {
    showError(error);
  }
};

const updateDevelopment = async (development, attributes) => {
  try {
    const { data } = await DevelopmentsAPI.update(development.id, {
      development: attributes,
    });
    replaceDevelopment({ ...data, sync_status: 'pending' });
    useAlert(t('CAPTAIN.DEVELOPMENTS.API.SAVE_SUCCESS'));
    pollWhileSyncing();
    return true;
  } catch (error) {
    showError(error);
    return false;
  }
};

const openEdit = development => {
  editing.value = development;
  editDialog.value.open();
};

const saveEdit = async attributes => {
  const saved = await updateDevelopment(editing.value, attributes);
  if (saved) editDialog.value.close();
};

const resync = async development => {
  try {
    const { data } = await DevelopmentsAPI.resync(development.id);
    replaceDevelopment(data);
    useAlert(t('CAPTAIN.DEVELOPMENTS.API.RESYNC_SUCCESS'));
    pollWhileSyncing();
  } catch (error) {
    showError(error);
  }
};

const confirmDelete = development => {
  deleting.value = development;
  deleteDialog.value.open();
};

const destroyDevelopment = async () => {
  try {
    await DevelopmentsAPI.delete(deleting.value.id);
    developments.value = developments.value.filter(
      d => d.id !== deleting.value.id
    );
    deleteDialog.value.close();
    useAlert(t('CAPTAIN.DEVELOPMENTS.API.DELETE_SUCCESS'));
  } catch (error) {
    showError(error);
  }
};

// Soltar a todos / regresar al bot de flujos, según el estado actual de la ficha.
const confirmRelease = development => {
  releasing.value = development;
  releaseDialog.value.open();
};

const releaseParams = computed(() => ({
  name: releasing.value?.name || '',
  inboxes: (releasing.value?.inbox_names || []).join(', '),
}));
const releaseTitle = computed(() =>
  releasing.value?.live
    ? t('CAPTAIN.DEVELOPMENTS.ROLLBACK_TITLE', releaseParams.value)
    : t('CAPTAIN.DEVELOPMENTS.GO_LIVE_TITLE', releaseParams.value)
);
const releaseDescription = computed(() =>
  releasing.value?.live
    ? t('CAPTAIN.DEVELOPMENTS.ROLLBACK_CONFIRM', releaseParams.value)
    : t('CAPTAIN.DEVELOPMENTS.GO_LIVE_CONFIRM', releaseParams.value)
);

const toggleRelease = async () => {
  const development = releasing.value;
  try {
    const { data } = development.live
      ? await DevelopmentsAPI.rollback(development.id)
      : await DevelopmentsAPI.goLive(development.id);
    replaceDevelopment(data);
    releaseDialog.value.close();
    useAlert(
      development.live
        ? t('CAPTAIN.DEVELOPMENTS.ROLLBACK_SUCCESS')
        : t('CAPTAIN.DEVELOPMENTS.GO_LIVE_SUCCESS')
    );
  } catch (error) {
    showError(error);
  }
};

const formatTime = timestamp =>
  timestamp ? new Date(timestamp * 1000).toLocaleString() : '—';

const syncStatusLabel = status =>
  ({
    pending: t('CAPTAIN.DEVELOPMENTS.SYNC_STATUS.pending'),
    synced: t('CAPTAIN.DEVELOPMENTS.SYNC_STATUS.synced'),
    failed: t('CAPTAIN.DEVELOPMENTS.SYNC_STATUS.failed'),
  })[status] || status;

const developmentSummary = development =>
  t('CAPTAIN.DEVELOPMENTS.SUMMARY', {
    bot: development.agent_bot_name,
    faqs: t('CAPTAIN.DEVELOPMENTS.FAQS', { count: development.faq_count }),
    sync: t('CAPTAIN.DEVELOPMENTS.LAST_SYNC', {
      time: formatTime(development.last_synced_at),
    }),
  });

onMounted(load);
onBeforeUnmount(() => clearTimeout(pollTimer));
</script>

<template>
  <PageLayout
    :header-title="t('CAPTAIN.DEVELOPMENTS.TITLE')"
    :is-fetching="isFetching"
    :show-know-more="false"
    :show-pagination-footer="false"
    :show-assistant-switcher="false"
  >
    <template #body>
      <SettingsHeader
        :heading="t('CAPTAIN.DEVELOPMENTS.TITLE')"
        :description="t('CAPTAIN.DEVELOPMENTS.DESCRIPTION')"
      />
      <div class="flex justify-end mt-6">
        <Button
          :label="t('CAPTAIN.DEVELOPMENTS.ADD')"
          icon="i-lucide-plus"
          sm
          @click="openAddDialog"
        />
      </div>

      <p v-if="!developments.length" class="mt-4 text-sm text-n-slate-11">
        {{ t('CAPTAIN.DEVELOPMENTS.EMPTY') }}
      </p>

      <div class="flex flex-col gap-3 mt-4">
        <div
          v-for="development in developments"
          :key="development.id"
          class="flex flex-col gap-3 p-4 rounded-xl outline outline-1 outline-n-weak bg-n-solid-1"
        >
          <div class="flex flex-wrap items-center justify-between gap-3">
            <div class="flex flex-col min-w-0">
              <span class="text-base font-medium text-n-slate-12">
                {{ development.name }}
              </span>
              <span class="text-xs text-n-slate-11">
                {{ developmentSummary(development) }}
              </span>
            </div>
            <span
              class="px-2 py-0.5 text-xs font-medium rounded-md"
              :class="
                development.live
                  ? 'bg-n-teal-3 text-n-teal-11'
                  : 'bg-n-slate-3 text-n-slate-11'
              "
            >
              {{
                development.live
                  ? t('CAPTAIN.DEVELOPMENTS.LIVE_BADGE')
                  : t('CAPTAIN.DEVELOPMENTS.FLOW_BADGE')
              }}
            </span>
            <span
              v-if="development.pilot_phone_numbers?.length"
              class="px-2 py-0.5 text-xs font-medium rounded-md bg-n-amber-3 text-n-amber-11"
            >
              {{
                t('CAPTAIN.DEVELOPMENTS.PILOT_BADGE', {
                  count: development.pilot_phone_numbers.length,
                })
              }}
            </span>
            <span
              class="px-2 py-0.5 text-xs font-medium rounded-md"
              :class="SYNC_CLASSES[development.sync_status]"
              :title="development.last_sync_error || ''"
            >
              {{ syncStatusLabel(development.sync_status) }}
            </span>
          </div>

          <div class="flex flex-wrap items-center justify-between gap-3">
            <div class="flex flex-wrap items-center gap-4">
              <label class="flex items-center gap-2 text-sm text-n-slate-11">
                {{ t('CAPTAIN.DEVELOPMENTS.ASSISTANT') }}
                <Select
                  :model-value="development.assistant_id || ''"
                  :options="assistantOptions"
                  @update:model-value="
                    value =>
                      updateDevelopment(development, {
                        assistant_id: value || null,
                      })
                  "
                />
              </label>
              <label class="flex items-center gap-2 text-sm text-n-slate-11">
                {{ t('CAPTAIN.DEVELOPMENTS.ACTIVE') }}
                <Switch
                  :model-value="development.active"
                  @update:model-value="
                    value => updateDevelopment(development, { active: value })
                  "
                />
              </label>
            </div>
            <div class="flex items-center gap-2">
              <Button
                :label="t('CAPTAIN.DEVELOPMENTS.EDIT')"
                sm
                faded
                slate
                @click="openEdit(development)"
              />
              <Button
                :label="
                  development.live
                    ? t('CAPTAIN.DEVELOPMENTS.ROLLBACK')
                    : t('CAPTAIN.DEVELOPMENTS.GO_LIVE')
                "
                sm
                faded
                :teal="!development.live"
                :amber="development.live"
                @click="confirmRelease(development)"
              />
              <Button
                :label="t('CAPTAIN.DEVELOPMENTS.RESYNC')"
                sm
                ghost
                slate
                @click="resync(development)"
              />
              <Button
                :label="t('CAPTAIN.DEVELOPMENTS.DELETE')"
                sm
                ghost
                ruby
                @click="confirmDelete(development)"
              />
            </div>
          </div>
        </div>
      </div>

      <Dialog
        ref="addDialog"
        :title="t('CAPTAIN.DEVELOPMENTS.ADD_TITLE')"
        :description="t('CAPTAIN.DEVELOPMENTS.ADD_DESCRIPTION')"
        :confirm-button-label="t('CAPTAIN.DEVELOPMENTS.ADD')"
        :disable-confirm-button="!newBotId"
        @confirm="createDevelopment"
      >
        <Select
          v-if="botOptions.length"
          v-model="newBotId"
          :options="botOptions"
        />
        <p v-else class="text-sm text-n-slate-11">
          {{ t('CAPTAIN.DEVELOPMENTS.NO_AVAILABLE_BOTS') }}
        </p>
      </Dialog>

      <Dialog
        ref="editDialog"
        :title="
          t('CAPTAIN.DEVELOPMENTS.FORM.TITLE', { name: editing?.name || '' })
        "
        :show-confirm-button="false"
        :show-cancel-button="false"
        width="3xl"
      >
        <DevelopmentForm
          v-if="editing"
          :key="editing.id"
          :development="editing"
          @save="saveEdit"
          @cancel="editDialog.close()"
        />
      </Dialog>

      <Dialog
        ref="releaseDialog"
        type="alert"
        :title="releaseTitle"
        :description="releaseDescription"
        :confirm-button-label="
          releasing?.live
            ? t('CAPTAIN.DEVELOPMENTS.ROLLBACK')
            : t('CAPTAIN.DEVELOPMENTS.GO_LIVE')
        "
        @confirm="toggleRelease"
      />

      <Dialog
        ref="deleteDialog"
        type="alert"
        :title="t('CAPTAIN.DEVELOPMENTS.DELETE')"
        :description="
          t('CAPTAIN.DEVELOPMENTS.DELETE_CONFIRM', {
            name: deleting?.name || '',
          })
        "
        :confirm-button-label="t('CAPTAIN.DEVELOPMENTS.DELETE')"
        @confirm="destroyDevelopment"
      />
    </template>
  </PageLayout>
</template>
