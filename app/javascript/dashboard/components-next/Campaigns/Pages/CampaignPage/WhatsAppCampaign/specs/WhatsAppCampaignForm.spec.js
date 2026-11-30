import { computed } from 'vue';
import { shallowMount } from '@vue/test-utils';
import WhatsAppCampaignForm from '../WhatsAppCampaignForm.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';

const templates = [
  { id: 't-1', name: 'fuego_masterplan', language: 'es_MX', components: [] },
  { id: 't-2', name: 'fuego_reactivacion', language: 'es_MX', components: [] },
];

const getters = {
  'campaigns/getUIFlags': { isCreating: false },
  'labels/getLabels': [],
  'inboxes/getWhatsAppInboxes': [{ id: 5, name: 'Fuego | Terraquia' }],
  'inboxes/getFilteredWhatsAppTemplates': inboxId =>
    inboxId === 5 ? templates : [],
  'customViews/getContactCustomViews': [],
};

vi.mock('dashboard/composables/store', () => ({
  useMapGetter: name => computed(() => getters[name]),
}));
vi.mock('dashboard/api/campaigns', () => ({ default: {} }));
vi.mock('dashboard/api/contacts', () => ({ default: {} }));

const templateComboBox = wrapper =>
  wrapper
    .findAllComponents(ComboBox)
    .find(combo => combo.attributes('id') === 'template');

describe('WhatsAppCampaignForm', () => {
  // Al abrir "Editar" el inbox ya viene puesto, asi que las opciones de plantilla existen desde el primer render:
  // la plantilla guardada tiene que quedar preseleccionada sin esperar a que cambien.
  it('preselects the saved template when editing a campaign', () => {
    const wrapper = shallowMount(WhatsAppCampaignForm, {
      props: {
        selectedCampaign: {
          id: 465,
          title: 'QA upgrade',
          inbox: { id: 5 },
          audience_type: 'labels',
          audience: [{ id: 654, type: 'Label' }],
          scheduled_at: 1799942400,
          template_params: { name: 'fuego_reactivacion' },
        },
      },
    });

    expect(templateComboBox(wrapper).props('modelValue')).toBe('t-2');
  });

  it('leaves the template empty when creating a campaign', () => {
    const wrapper = shallowMount(WhatsAppCampaignForm);

    expect(templateComboBox(wrapper).props('modelValue')).toBeNull();
  });
});
