require 'rails_helper'

RSpec.describe Conversation, '#bot_handoff!' do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account, enable_auto_assignment: false) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:development) { create(:captain_development, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }

  before do
    create(:agent_bot_inbox, inbox: inbox, agent_bot: development.agent_bot)
    conversation.update_columns(status: described_class.statuses[:pending]) # rubocop:disable Rails/SkipsModelValidations
  end

  it 'assigns the development handoff agent when nobody was assigned' do
    development.update!(handoff_assignee: agent)

    conversation.bot_handoff!

    expect(conversation.reload).to be_open
    expect(conversation.assignee).to eq(agent)
  end

  it 'keeps the conversation unassigned when the development has no handoff agent' do
    conversation.bot_handoff!

    expect(conversation.reload.assignee).to be_nil
  end

  it 'does not override an existing assignee' do
    other = create(:user, account: account, role: :agent)
    development.update!(handoff_assignee: agent)
    conversation.update_columns(assignee_id: other.id) # rubocop:disable Rails/SkipsModelValidations

    conversation.reload.bot_handoff!

    expect(conversation.reload.assignee).to eq(other)
  end
end
