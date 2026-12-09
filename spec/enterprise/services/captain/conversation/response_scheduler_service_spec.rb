require 'rails_helper'

RSpec.describe Captain::Conversation::ResponseSchedulerService do
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:key) { Captain::Conversation::MessageHistoryBuilderService::HISTORY_START_KEY }

  def incoming(content)
    create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :incoming, content: content)
  end

  context 'with a sales assistant (it has a development sheet)' do
    before do
      create(:captain_development, account: account, assistant: assistant,
                                   agent_bot: create(:agent_bot, :internal_flow, account: account))
    end

    it 'starts the history at the first message it handles and keeps it afterwards' do
      create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :outgoing,
                       content: '3️⃣ Hablar con un asesor')
      first = incoming('Hola')
      described_class.new(message: first, assistant: assistant).perform
      described_class.new(message: incoming('¿Cuánto cuesta?'), assistant: assistant).perform

      expect(conversation.reload.additional_attributes[key]).to eq(first.id)
      expect(Captain::Conversation::ResponseBuilderJob).to have_been_enqueued.twice
    end
  end

  it 'leaves the full history for assistants without a development sheet' do
    described_class.new(message: incoming('Hola'), assistant: assistant).perform

    expect(conversation.reload.additional_attributes).not_to have_key(key)
  end
end
