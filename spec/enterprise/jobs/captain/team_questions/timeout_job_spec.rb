require 'rails_helper'

RSpec.describe Captain::TeamQuestions::TimeoutJob do
  let(:account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account, config: { 'handoff_message' => 'Te paso con un asesor' }) }
  let(:inbox) { create(:inbox, account: account, enable_auto_assignment: false) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:development) { create(:captain_development, account: account, assistant: assistant, handoff_assignee: agent) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:team_question) { create(:captain_team_question, assistant: assistant, conversation: conversation, development: development) }

  before do
    create(:agent_bot_inbox, inbox: inbox, agent_bot: development.agent_bot)
    create(:message, conversation: conversation, message_type: :incoming, account: account, inbox: inbox)
    conversation.update_columns(status: Conversation.statuses[:pending]) # rubocop:disable Rails/SkipsModelValidations
  end

  it 'expires the question, hands off and assigns the development agent' do
    team_question.update_columns(expires_at: 1.minute.ago) # rubocop:disable Rails/SkipsModelValidations

    described_class.perform_now(team_question)

    expect(team_question.reload).to be_expired
    conversation.reload
    expect(conversation).to be_open
    expect(conversation.assignee).to eq(agent)
    expect(conversation.messages.where(private: true).last.content).to include('no respondió a tiempo')
    expect(conversation.messages.where(private: false).outgoing.last.content).to eq('Te paso con un asesor')
  end

  it 'does nothing when the question was already answered' do
    team_question.update_columns(expires_at: 1.minute.ago, status: Captain::TeamQuestion.statuses[:answered]) # rubocop:disable Rails/SkipsModelValidations

    described_class.perform_now(team_question)

    expect(conversation.reload).to be_pending
  end

  it 'does nothing before the question expires' do
    described_class.perform_now(team_question)

    expect(team_question.reload).to be_pending
    expect(conversation.reload).to be_pending
  end

  it 'only expires the question when an advisor already has the conversation' do
    team_question.update_columns(expires_at: 1.minute.ago) # rubocop:disable Rails/SkipsModelValidations
    conversation.update!(status: :open)

    expect { described_class.perform_now(team_question) }.not_to(change { conversation.messages.count })
    expect(team_question.reload).to be_expired
  end
end
