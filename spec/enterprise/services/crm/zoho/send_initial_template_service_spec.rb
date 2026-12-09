require 'rails_helper'

# Con la ficha de Captain ligada al inbox, la plantilla automática de Zoho encuentra el inbox del desarrollo
# aunque el bot de flujos ya no esté en el inbox (inbox atendido por Captain).
describe Crm::Zoho::SendInitialTemplateService do
  let(:account) { create(:account) }
  let(:whatsapp_channel) do
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', validate_provider_config: false, sync_templates: false)
  end
  let(:inbox) { whatsapp_channel.inbox }
  let(:agent_bot) { create(:agent_bot, :internal_flow, account: account, bot_config: { 'variables' => { 'desarrollo' => '777' } }) }
  let(:params) do
    { phone: '5215551234567', contact_name: 'Juan Perez', desarrollo: '777', template_name: 'test_no_params_template',
      template_language: 'en', body_params: [] }
  end

  before do
    create(:captain_development, account: account, agent_bot: agent_bot, inbox: inbox)
    stub_request(:post, /graph\.facebook\.com.*messages/)
      .to_return(status: 200, body: { messages: [{ id: 'wamid.zoho777' }] }.to_json, headers: { 'Content-Type' => 'application/json' })
  end

  it 'sends the template through the sheet inbox when no flow bot is linked' do
    expect(inbox.agent_bot).to be_nil

    described_class.new(account, params).perform

    expect(inbox.conversations.last.messages.last.source_id).to eq('wamid.zoho777')
  end
end
