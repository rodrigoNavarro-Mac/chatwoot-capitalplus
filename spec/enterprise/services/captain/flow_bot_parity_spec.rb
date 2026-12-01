require 'rails_helper'

# Comportamientos del bot de flujos que se conservan al pasar un inbox a Captain.
RSpec.describe 'Captain parity with flow bots' do # rubocop:disable RSpec/DescribeClass
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:agent_bot) do
    create(:agent_bot, :internal_flow, account: account,
                                       bot_config: {
                                         'variables' => { 'desarrollo' => 'Fuego' },
                                         'reactivation' => { 'enabled' => true, 'message' => '¿Sigues interesado en {{desarrollo}}?' }
                                       })
  end
  let(:contact) { create(:contact, account: account) }

  before do
    create(:agent_bot_inbox, agent_bot: agent_bot, inbox: inbox, status: :inactive)
    create(:captain_inbox, captain_assistant: assistant, inbox: inbox)
    account.enable_features!('captain_integration')
  end

  describe 'Inbox#development_key with the flow bot link inactive' do
    it 'still resolves the development from the bot variables' do
      expect(inbox.reload.development_key).to eq('Fuego')
      expect(inbox.external_bot_active?).to be(false)
    end
  end

  describe 'response window handoff' do
    let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, status: :pending) }

    it 'hands off a sales assistant conversation without answering when the window is closed' do
      create(:captain_development, account: account, agent_bot: agent_bot, assistant: assistant)
      # La conversación nació dentro de la ventana (fuera de horario) y luego empezó el horario laboral.
      assistant.update!(config: assistant.config.merge('response_window' => 'outside_business_hours'))
      inbox.update!(working_hours_enabled: true)
      allow_any_instance_of(Inbox).to receive(:out_of_office?).and_return(true) # rubocop:disable RSpec/AnyInstance
      conversation
      allow_any_instance_of(Inbox).to receive(:out_of_office?).and_return(false) # rubocop:disable RSpec/AnyInstance
      expect(Captain::Conversation::ResponseSchedulerService).not_to receive(:new)

      create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :incoming, sender: contact)

      expect(conversation.reload).to be_open
      expect(conversation.messages.where(private: true).last.content).to include('ventana de atención')
    end
  end

  describe AgentBots::ReactivationJob do
    let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, status: :pending) }

    before do
      create(:captain_development, account: account, agent_bot: agent_bot, assistant: assistant)
      conversation.messages.create!(account: account, inbox: inbox, message_type: :outgoing, content: '¡Hola!', sender: assistant)
      conversation.update_columns(last_activity_at: 21.hours.ago) # rubocop:disable Rails/SkipsModelValidations
    end

    it 'sends the bot reactivation message signed by the assistant, only once' do
      described_class.perform_now
      described_class.perform_now

      reactivations = conversation.messages.where(content: '¿Sigues interesado en Fuego?')
      expect(reactivations.count).to eq(1)
      expect(reactivations.first.sender).to eq(assistant)
      expect(conversation.reload.custom_attributes['_bot_reactivated_at']).to be_present
    end

    it 'skips conversations where the customer spoke last' do
      conversation.messages.create!(account: account, inbox: inbox, message_type: :incoming, content: 'ok', sender: contact)
      conversation.update_columns(last_activity_at: 21.hours.ago) # rubocop:disable Rails/SkipsModelValidations

      described_class.perform_now

      expect(conversation.messages.where(content: '¿Sigues interesado en Fuego?')).to be_empty
    end
  end

  describe '/ia private note' do
    let(:agent) { create(:user, account: account, role: :agent) }
    let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, status: :open, assignee: agent) }

    it 'returns the conversation to the inbox assistant' do
      message = create(:message, conversation: conversation, account: account, inbox: inbox,
                                 message_type: :outgoing, private: true, content: '/ia', sender: agent)
      event = Events::Base.new('message.created', Time.zone.now, message: message)

      AgentBotListener.instance.message_created(event)

      conversation.reload
      expect(conversation).to be_pending
      expect(conversation.assignee).to be_nil
      expect(conversation.ai_assignee).to eq(assistant)
    end
  end
end
