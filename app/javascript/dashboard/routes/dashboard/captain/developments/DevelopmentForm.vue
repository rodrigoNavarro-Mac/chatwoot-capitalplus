<script setup>
import { computed, reactive } from 'vue';
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';

const props = defineProps({
  development: { type: Object, required: true },
});
const emit = defineEmits(['save', 'cancel']);

const { t } = useI18n();

// Mismo orden y etiquetas que Captain::Development::EXTRA_DETAIL_FIELDS (el backend genera el texto final).
const EXTRA_FIELDS = [
  'formas_pago',
  'enganche',
  'creditos_aceptados',
  'disponibilidad',
  'fecha_entrega_detalle',
  'brochure_url',
  'maps_url',
];
const SERVER_LABELS = {
  formas_pago: 'Formas de pago',
  enganche: 'Enganche',
  creditos_aceptados: 'Créditos aceptados',
  disponibilidad: 'Disponibilidad',
  fecha_entrega_detalle: 'Fecha de entrega',
  brochure_url: 'Brochure',
  maps_url: 'Ubicación en mapa',
};

const initialExtras = props.development.extra_details || {};
const form = reactive({
  extra: Object.fromEntries(
    EXTRA_FIELDS.map(key => [key, initialExtras[key] || ''])
  ),
  tipologias: (initialExtras.tipologias || []).map(tipologia => ({
    nombre: tipologia.nombre || '',
    m2: tipologia.m2 || '',
    precio: tipologia.precio || '',
  })),
  notes: props.development.notes || '',
  pilotPhones: (props.development.pilot_phone_numbers || []).join('\n'),
});

const botVariables = computed(() =>
  Object.entries(props.development.bot_variables || {})
);

const addTipologia = () =>
  form.tipologias.push({ nombre: '', m2: '', precio: '' });
const removeTipologia = index => form.tipologias.splice(index, 1);

// La sección del bot viene ya renderizada por el servidor; el resto se arma aquí en vivo.
const botSection = computed(() => {
  const preview = props.development.knowledge_preview || '';
  const cut = preview.search(/\n\n## (Información adicional|Tipologías|Notas)/);
  return cut === -1 ? preview : preview.slice(0, cut);
});

const previewText = computed(() => {
  const sections = [botSection.value];
  const extraLines = EXTRA_FIELDS.filter(key => form.extra[key].trim()).map(
    key => `- ${SERVER_LABELS[key]}: ${form.extra[key].trim()}`
  );
  if (extraLines.length)
    sections.push(`## Información adicional\n${extraLines.join('\n')}`);
  const tipologiaLines = form.tipologias
    .map(({ nombre, m2, precio }) =>
      [nombre, m2 && `${m2} m²`, precio].filter(Boolean).join(' · ')
    )
    .filter(Boolean)
    .map(line => `- ${line}`);
  if (tipologiaLines.length)
    sections.push(`## Tipologías\n${tipologiaLines.join('\n')}`);
  if (form.notes.trim()) sections.push(`## Notas\n${form.notes.trim()}`);
  return sections.join('\n\n');
});

const fieldLabels = computed(() => ({
  formas_pago: t('CAPTAIN.DEVELOPMENTS.FORM.FIELDS.formas_pago'),
  enganche: t('CAPTAIN.DEVELOPMENTS.FORM.FIELDS.enganche'),
  creditos_aceptados: t('CAPTAIN.DEVELOPMENTS.FORM.FIELDS.creditos_aceptados'),
  disponibilidad: t('CAPTAIN.DEVELOPMENTS.FORM.FIELDS.disponibilidad'),
  fecha_entrega_detalle: t(
    'CAPTAIN.DEVELOPMENTS.FORM.FIELDS.fecha_entrega_detalle'
  ),
  brochure_url: t('CAPTAIN.DEVELOPMENTS.FORM.FIELDS.brochure_url'),
  maps_url: t('CAPTAIN.DEVELOPMENTS.FORM.FIELDS.maps_url'),
}));

const maxLength = computed(() => props.development.max_knowledge_length);
const isTooLong = computed(() => previewText.value.length > maxLength.value);

const save = () => {
  const extraDetails = Object.fromEntries(
    EXTRA_FIELDS.filter(key => form.extra[key].trim()).map(key => [
      key,
      form.extra[key].trim(),
    ])
  );
  const tipologias = form.tipologias.filter(
    ({ nombre, m2, precio }) => nombre || m2 || precio
  );
  if (tipologias.length) extraDetails.tipologias = tipologias;
  const pilotPhoneNumbers = form.pilotPhones
    .split(/[\n,]/)
    .map(phone => phone.trim())
    .filter(Boolean);
  emit('save', {
    extra_details: extraDetails,
    notes: form.notes,
    pilot_phone_numbers: pilotPhoneNumbers,
  });
};
</script>

<template>
  <div class="flex flex-col gap-6 max-h-[70vh] overflow-y-auto pr-1">
    <section class="flex flex-col gap-2">
      <h3 class="text-sm font-medium text-n-slate-12">
        {{ t('CAPTAIN.DEVELOPMENTS.FORM.BOT_DATA') }}
      </h3>
      <p class="text-xs text-n-slate-11">
        {{ t('CAPTAIN.DEVELOPMENTS.FORM.BOT_DATA_HELP') }}
      </p>
      <dl
        class="grid grid-cols-[minmax(8rem,auto)_1fr] gap-x-4 gap-y-1 text-sm"
      >
        <template v-for="[key, value] in botVariables" :key="key">
          <dt class="text-n-slate-11">{{ key }}</dt>
          <dd class="text-n-slate-12 break-words">{{ value }}</dd>
        </template>
      </dl>
    </section>

    <section class="flex flex-col gap-3">
      <h3 class="text-sm font-medium text-n-slate-12">
        {{ t('CAPTAIN.DEVELOPMENTS.FORM.EXTRA') }}
      </h3>
      <div class="grid grid-cols-1 gap-3 md:grid-cols-2">
        <Input
          v-for="key in EXTRA_FIELDS"
          :key="key"
          v-model="form.extra[key]"
          :label="fieldLabels[key]"
        />
      </div>
    </section>

    <section class="flex flex-col gap-3">
      <div class="flex items-center justify-between">
        <h3 class="text-sm font-medium text-n-slate-12">
          {{ t('CAPTAIN.DEVELOPMENTS.FORM.TIPOLOGIAS') }}
        </h3>
        <Button
          :label="t('CAPTAIN.DEVELOPMENTS.FORM.ADD_TIPOLOGIA')"
          icon="i-lucide-plus"
          xs
          ghost
          slate
          @click="addTipologia"
        />
      </div>
      <div
        v-for="(tipologia, index) in form.tipologias"
        :key="index"
        class="grid grid-cols-[1fr_6rem_8rem_auto] items-end gap-2"
      >
        <Input
          v-model="tipologia.nombre"
          :label="t('CAPTAIN.DEVELOPMENTS.FORM.TIPOLOGIA_NOMBRE')"
        />
        <Input
          v-model="tipologia.m2"
          :label="t('CAPTAIN.DEVELOPMENTS.FORM.TIPOLOGIA_M2')"
        />
        <Input
          v-model="tipologia.precio"
          :label="t('CAPTAIN.DEVELOPMENTS.FORM.TIPOLOGIA_PRECIO')"
        />
        <Button
          icon="i-lucide-trash-2"
          xs
          ghost
          ruby
          @click="removeTipologia(index)"
        />
      </div>
    </section>

    <section class="flex flex-col gap-2">
      <TextArea
        v-model="form.notes"
        :label="t('CAPTAIN.DEVELOPMENTS.FORM.NOTES')"
        :placeholder="t('CAPTAIN.DEVELOPMENTS.FORM.NOTES_PLACEHOLDER')"
        :max-length="maxLength"
        auto-height
        min-height="6rem"
      />
    </section>

    <section class="flex flex-col gap-2">
      <h3 class="text-sm font-medium text-n-slate-12">
        {{ t('CAPTAIN.DEVELOPMENTS.FORM.PILOT') }}
      </h3>
      <p class="text-xs text-n-slate-11">
        {{ t('CAPTAIN.DEVELOPMENTS.FORM.PILOT_HELP') }}
      </p>
      <TextArea
        v-model="form.pilotPhones"
        :placeholder="t('CAPTAIN.DEVELOPMENTS.FORM.PILOT_PLACEHOLDER')"
        :max-length="2000"
        auto-height
        min-height="4rem"
      />
    </section>

    <section class="flex flex-col gap-2">
      <div class="flex items-center justify-between">
        <h3 class="text-sm font-medium text-n-slate-12">
          {{ t('CAPTAIN.DEVELOPMENTS.FORM.PREVIEW') }}
        </h3>
        <span
          class="text-xs"
          :class="isTooLong ? 'text-n-ruby-11' : 'text-n-slate-11'"
        >
          {{
            t('CAPTAIN.DEVELOPMENTS.FORM.CHARACTERS', {
              count: previewText.length,
              max: maxLength,
            })
          }}
        </span>
      </div>
      <p
        class="p-3 mb-0 text-xs whitespace-pre-wrap rounded-lg bg-n-alpha-black2 text-n-slate-12"
      >
        {{ previewText }}
      </p>
    </section>

    <div class="flex justify-end gap-2">
      <Button
        :label="t('CAPTAIN.DEVELOPMENTS.FORM.CANCEL')"
        faded
        slate
        @click="emit('cancel')"
      />
      <Button
        :label="t('CAPTAIN.DEVELOPMENTS.FORM.SAVE')"
        :disabled="isTooLong"
        @click="save"
      />
    </div>
  </div>
</template>
