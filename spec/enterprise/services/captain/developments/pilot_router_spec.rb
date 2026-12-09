require 'rails_helper'

RSpec.describe Captain::Developments::PilotRouter do
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:agent_bot) do
    create(:agent_bot, :internal_flow, account: account, bot_config: { 'variables' => { 'desarrollo' => 'Fuego' } })
  end
  let!(:development) do
    create(:captain_development, account: account, agent_bot: agent_bot, assistant: assistant,
                                 pilot_phone_numbers: ['55 1234 5678'])
  end
  let(:pilot_contact) { create(:contact, account: account, phone_number: '+5215512345678') }
  let(:other_contact) { create(:contact, account: account, phone_number: '+5215599999999') }

  before do
    create(:agent_bot_inbox, agent_bot: agent_bot, inbox: inbox)
    account.enable_features!('captain_integration')
    clear_enqueued_jobs
  end

  def incoming_message(contact, status: :pending)
    conversation = create(:conversation, account: account, inbox: inbox, contact: contact)
    conversation.update_columns(status: Conversation.statuses[status]) # rubocop:disable Rails/SkipsModelValidations
    create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :incoming, sender: contact)
  end

  it 'sends pilot contacts to the development assistant, whatever the phone format' do
    message = incoming_message(pilot_contact)

    expect(described_class.route(agent_bot, message)).to be(true)
    expect(Captain::Conversation::ResponseBuilderJob).to have_been_enqueued.with(message.conversation, assistant, message.id)
  end

  it 'starts the history once and keeps it while the agent handles the conversation' do
    first = incoming_message(pilot_contact)
    described_class.route(agent_bot, first)
    second = create(:message, conversation: first.conversation, account: account, inbox: inbox, message_type: :incoming, sender: pilot_contact)
    described_class.route(agent_bot, second)

    expect(first.conversation.reload.additional_attributes['captain_history_start_message_id']).to eq(first.id)
  end

  it 'leaves everyone else to the flow bot' do
    expect(described_class.route(agent_bot, incoming_message(other_contact))).to be(false)
    expect(Captain::Conversation::ResponseBuilderJob).not_to have_been_enqueued
  end

  it 'answers pilot contacts even when the assistant window is closed (business hours)' do
    allow_any_instance_of(Captain::Assistant).to receive(:available_now?).and_return(false) # rubocop:disable RSpec/AnyInstance

    expect(described_class.route(agent_bot, incoming_message(pilot_contact))).to be(true)
  end

  it 'takes back a pilot conversation that was handed off to an advisor' do
    message = incoming_message(pilot_contact, status: :open)
    agent = create(:user, account: account)
    message.conversation.update!(assignee: agent)
    create(:message, conversation: message.conversation, account: account, inbox: inbox, message_type: :outgoing, sender: agent)

    expect(described_class.route(agent_bot, message)).to be(true)
    expect(message.conversation.reload).to have_attributes(status: 'pending', assignee_id: nil)
    expect(message.conversation.messages.where(private: true).last.content).to include('el agente retoma')
    expect(message.conversation.additional_attributes['captain_history_start_message_id']).to eq(message.id)
    expect(Captain::Conversation::ResponseBuilderJob).to have_been_enqueued.with(message.conversation, assistant, message.id)
  end

  it 'does nothing without the captain feature, an assistant or when the sheet is inactive' do
    message = incoming_message(pilot_contact)

    account.disable_features!('captain_integration')
    expect(described_class.route(agent_bot, Message.find(message.id))).to be(false)

    account.enable_features!('captain_integration')
    development.update!(active: false)
    expect(described_class.route(AgentBot.find(agent_bot.id), Message.find(message.id))).to be(false)
  end

  describe 'integration with the flow job' do
    it 'skips the flow handler for pilot contacts' do
      message = incoming_message(pilot_contact)
      expect(AgentBots::InternalFlowHandlerService).not_to receive(:new)

      AgentBots::InternalFlowJob.perform_now(agent_bot.id, message.webhook_data)
    end

    it 'keeps running the flow handler for other contacts' do
      message = incoming_message(other_contact)
      handler = instance_double(AgentBots::InternalFlowHandlerService, perform: true)
      allow(AgentBots::InternalFlowHandlerService).to receive(:new).and_return(handler)

      AgentBots::InternalFlowJob.perform_now(agent_bot.id, message.webhook_data)

      expect(handler).to have_received(:perform)
    end
  end

  describe Captain::Development do
    it 'normalizes the pilot list and rejects short numbers' do
      development.update!(pilot_phone_numbers: [' +52 55 1234 5678 ', '', '+52 55 1234 5678'])
      expect(development.pilot_phone_numbers).to eq(['+52 55 1234 5678'])

      development.pilot_phone_numbers = ['12345']
      expect(development).not_to be_valid
    end
  end
end
