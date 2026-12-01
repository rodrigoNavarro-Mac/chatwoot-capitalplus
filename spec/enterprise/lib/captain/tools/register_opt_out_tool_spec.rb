require 'rails_helper'

RSpec.describe Captain::Tools::RegisterOptOutTool, type: :model do
  let(:account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:tool) { described_class.new(assistant) }
  let(:inbox) { create(:inbox, account: account) }
  let(:contact) { create(:contact, account: account, phone_number: '+525512345678') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, status: :pending) }
  let(:tool_context) { Struct.new(:state).new({ conversation: { id: conversation.id } }) }

  before { allow(Campaigns::RecipientEligibility).to receive(:opt_out!) }

  it 'opts the contact out, says goodbye and resolves the conversation' do
    tool.perform(tool_context)

    expect(Campaigns::RecipientEligibility).to have_received(:opt_out!).with(account.id, '+525512345678')
    farewell = conversation.messages.outgoing.last
    expect(farewell.content).to eq(AgentBots::OptOutService::DEFAULT_FAREWELL)
    expect(farewell.sender).to eq(assistant)
    expect(conversation.reload).to be_resolved
    expect(tool_context.state[:captain_opt_out_completed]).to be(true)
  end

  it 'uses the baja message of the inbox flow bot, interpolated' do
    bot = create(:agent_bot, :internal_flow, account: account,
                                             bot_config: { 'variables' => { 'desarrollo' => 'Fuego' },
                                                           'baja' => { 'message' => 'Te dimos de baja de {{desarrollo}}.' } })
    create(:agent_bot_inbox, agent_bot: bot, inbox: inbox, status: :inactive)

    tool.perform(tool_context)

    expect(conversation.messages.outgoing.last.content).to eq('Te dimos de baja de Fuego.')
  end

  it 'marks the linked Zoho lead as Descartado' do
    hook = build(:integrations_hook, account: account, app_id: 'zoho_crm', status: 'enabled', settings: {})
    hook.save!(validate: false)
    contact.update!(additional_attributes: { 'external' => { 'zoho_id' => 'z1', 'zoho_module' => 'Leads' } })
    leads_client = instance_double(Crm::Zoho::Api::LeadsClient, update: true)
    allow(Crm::Zoho::Api::LeadsClient).to receive(:new).and_return(leads_client)

    tool.perform(tool_context)

    expect(leads_client).to have_received(:update).with('z1', { 'Lead_Status' => 'Descartado' })
  end
end
