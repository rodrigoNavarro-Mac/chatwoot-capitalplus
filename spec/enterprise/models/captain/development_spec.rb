require 'rails_helper'

RSpec.describe Captain::Development do
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let(:variables) do
    {
      'desarrollo' => 'Fuego', 'ciudad' => 'Av. Huayacán, Cancún', 'precio_desde' => '$1,372,750 MXN',
      'horario' => 'Te contactamos por WhatsApp en minutos', '_interno' => 'x', 'nueva_llave' => 'Valor nuevo', 'vacia' => ''
    }
  end
  let(:agent_bot) { create(:agent_bot, :internal_flow, account: account, bot_config: { 'variables' => variables }) }
  let(:development) { create(:captain_development, account: account, agent_bot: agent_bot) }

  describe '#name' do
    it 'uses the bot desarrollo variable' do
      expect(development.name).to eq('Fuego')
    end

    it 'falls back to the bot name' do
      development.update!(development_key: nil)
      agent_bot.update!(bot_config: {}, name: 'Bot 777')
      expect(development.reload.name).to eq('Bot 777')
    end

    it 'prefers the development key of the sheet' do
      development.update!(development_key: 'Fuego Cancún')
      expect(development.reload.name).to eq('Fuego Cancún')
    end
  end

  describe 'agent materials' do
    let(:inbox) { create(:inbox, account: account) }
    let(:development) { create(:captain_development, account: account, agent_bot: agent_bot, inbox: inbox) }

    before do
      create(:whatsapp_template_inbox_assignment, account: account, inbox: inbox, template_name: 'wa_segundo_intento',
                                                  media_url: 'https://files.example.com/brochure.pdf')
      create(:whatsapp_template_inbox_assignment, account: account, inbox: inbox, template_name: 'sin_archivo', media_url: nil)
    end

    it 'offers only the inbox templates that have a file' do
      expect(development.available_materials.pluck(:template_name)).to eq(['wa_segundo_intento'])
    end

    it 'resolves the file of each authorized material' do
      development.update!(agent_materials: [{ label: ' Brochure ', template_name: 'wa_segundo_intento' }])

      expect(development.material_for('brochure')).to include(label: 'Brochure', media_url: 'https://files.example.com/brochure.pdf')
    end

    it 'rejects templates without a file and repeated names' do
      development.agent_materials = [{ label: 'Brochure', template_name: 'sin_archivo' }]
      expect(development).not_to be_valid

      development.agent_materials = [{ label: 'Brochure', template_name: 'wa_segundo_intento' },
                                     { label: 'brochure', template_name: 'wa_segundo_intento' }]
      expect(development).not_to be_valid
    end
  end

  describe 'inbox and development key' do
    let(:inbox) { create(:inbox, account: account) }

    it 'takes the development key and the inbox from the flow bot when created' do
      create(:agent_bot_inbox, agent_bot: agent_bot, inbox: inbox)

      expect(development).to have_attributes(development_key: 'Fuego', inbox_id: inbox.id)
    end

    it 'keeps the inbox development key after the flow bot is removed from the inbox' do
      bot_inbox = create(:agent_bot_inbox, agent_bot: agent_bot, inbox: inbox)
      development
      bot_inbox.destroy!

      expect(inbox.reload.agent_bot).to be_nil
      expect(inbox.development_key).to eq('Fuego')
      expect(described_class.for_inbox(inbox)).to eq(development)
    end

    it 'rejects an inbox from another account' do
      development.inbox = create(:inbox)
      expect(development).not_to be_valid
    end
  end

  describe '#bot_variables' do
    it 'drops internal, excluded and blank variables' do
      expect(development.bot_variables.keys).to contain_exactly('ciudad', 'precio_desde', 'nueva_llave')
    end
  end

  describe '#to_knowledge_markdown' do
    before do
      development.update!(
        extra_details: { 'enganche' => '10%', 'tipologias' => [{ 'nombre' => 'Lote A', 'm2' => '161', 'precio' => '$1.3M' }] },
        notes: 'Aceptamos Infonavit.'
      )
    end

    it 'renders bot variables with readable labels' do
      markdown = development.to_knowledge_markdown

      expect(markdown).to start_with('# Desarrollo Fuego')
      expect(markdown).to include('- Precio desde: $1,372,750 MXN', '- Ciudad: Av. Huayacán, Cancún', '- Nueva llave: Valor nuevo')
    end

    it 'renders extra details, tipologías and notes' do
      markdown = development.to_knowledge_markdown

      expect(markdown).to include("## Información adicional\n- Enganche: 10%")
      expect(markdown).to include('- Lote A · 161 m² · $1.3M')
      expect(markdown).to include("## Notas\nAceptamos Infonavit.")
      expect(markdown).not_to include('WhatsApp en minutos')
    end

    it 'is deterministic' do
      expect(development.to_knowledge_markdown).to eq(described_class.find(development.id).to_knowledge_markdown)
    end
  end

  describe 'validations' do
    it 'rejects unknown extra detail fields' do
      development.extra_details = { 'inventado' => 'x' }
      expect(development).not_to be_valid
    end

    it 'rejects knowledge longer than the markdown document limit' do
      development.notes = 'a' * (described_class::MAX_KNOWLEDGE_LENGTH + 1)
      expect(development).not_to be_valid
    end

    it 'rejects an assistant from another account' do
      development.assistant = create(:captain_assistant)
      expect(development).not_to be_valid
    end
  end

  describe 'sync enqueueing' do
    it 'enqueues a sync when created and when knowledge changes' do
      expect { development }.to have_enqueued_job(Captain::Developments::SyncJob)
      expect { development.update!(notes: 'Nueva nota') }.to have_enqueued_job(Captain::Developments::SyncJob)
    end

    it 'enqueues a sync when the bot variables change, but not for other bot config changes' do
      development
      clear_enqueued_jobs

      expect { agent_bot.update!(bot_config: agent_bot.bot_config.merge('steps' => { 'a' => {} })) }
        .not_to have_enqueued_job(Captain::Developments::SyncJob)
      expect { agent_bot.update!(bot_config: agent_bot.bot_config.merge('variables' => variables.merge('precio_desde' => '$1.5M'))) }
        .to have_enqueued_job(Captain::Developments::SyncJob)
    end
  end
end
