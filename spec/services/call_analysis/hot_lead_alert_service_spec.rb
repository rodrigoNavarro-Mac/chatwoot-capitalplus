require 'rails_helper'

describe CallAnalysis::HotLeadAlertService do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, name: 'Eunice Vazquez') }
  let(:contact) do
    create(:contact, account: account, additional_attributes: { 'external' => { 'zoho_id' => 'Z1', 'zoho_module' => 'Leads' } })
  end
  let(:conversation) { create(:conversation, account: account, contact: contact, assignee: agent) }
  let(:call) do
    create(:call, account: account, conversation: conversation, contact: contact, provider: :aircall, accepted_by_agent: agent,
                  started_at: 10.minutes.ago)
  end
  let(:analysis) do
    create(:call_analysis, call: call, account: account, conversation_status: 'real', intent_level: 'alta',
                           outcome_type: 'accion_sin_fecha',
                           evidence: { 'intent_signals' => ['pregunta por enganche'], 'outcome_evidence' => 'te marco en un mes' })
  end
  let(:tasks_client) { instance_double(Crm::Zoho::Api::TasksClient, create: {}) }

  before do
    account.enable_features!('crm_integration')
    create(:integrations_hook, :zoho_crm, account: account, status: 'enabled')
    allow(Crm::Zoho::Api::TasksClient).to receive(:new).and_return(tasks_client)
  end

  it 'leaves a private note mentioning the assignee and a Zoho task for today' do
    described_class.new(analysis).perform

    note = conversation.messages.last
    expect(note).to be_private
    expect(note.content).to include("mention://user/#{agent.id}/").and include('te marco en un mes')
    expect(tasks_client).to have_received(:create).with(hash_including(zoho_id: 'Z1', zoho_module: 'Leads',
                                                                       details: hash_including(due_date: Date.current, owner_email: agent.email)))
    expect(analysis.reload.evidence['hot_lead_alert_at']).to be_present
  end

  it 'alerts only once per analysis' do
    2.times { described_class.new(analysis.reload).perform }

    expect(conversation.messages.where(private: true).count).to eq(1)
  end

  it 'never alerts for old calls (reanalysis or backfill must not add new messages)' do
    call.update!(started_at: 3.days.ago)

    expect { described_class.new(analysis).perform }.not_to(change { conversation.messages.count })
  end

  it 'does not apply when the call ended in an appointment' do
    analysis.update!(outcome_type: 'cita')

    expect(described_class.applies?(analysis)).to be false
  end
end
