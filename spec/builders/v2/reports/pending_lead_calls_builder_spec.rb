require 'rails_helper'

describe V2::Reports::PendingLeadCallsBuilder do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, name: 'Eunice Vazquez') }

  def new_lead(arrived_at, assignee: agent)
    conversation = create(:conversation, account: account, assignee: assignee)
    create(:message, :bot_message, account: account, conversation: conversation, created_at: arrived_at,
                                   additional_attributes: { 'template_params' => { 'name' => 'bienvenida' } })
    conversation
  end

  it 'lists new leads without calls, oldest first, and drops them once called' do
    older = new_lead(30.hours.ago)
    newer = new_lead(2.hours.ago)
    called = new_lead(5.hours.ago)
    create(:call, conversation: called, provider: :aircall, direction: :outgoing, created_at: 4.hours.ago)

    rows = described_class.new(account: account).build

    expect(rows.pluck(:conversation_id)).to eq([older.display_id, newer.display_id])
    expect(rows.first).to include(assignee_name: agent.available_name, age_hours: 30)
  end

  it 'filters by assignee' do
    new_lead(2.hours.ago)
    other = new_lead(3.hours.ago, assignee: create(:user, account: account))

    rows = described_class.new(account: account, agent_id: other.assignee_id).build

    expect(rows.pluck(:conversation_id)).to eq([other.display_id])
  end
end
