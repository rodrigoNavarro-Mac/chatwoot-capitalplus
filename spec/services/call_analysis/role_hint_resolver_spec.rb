require 'rails_helper'

describe CallAnalysis::RoleHintResolver do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account) }
  let(:contact) { create(:contact, account: account) }
  let(:conversation) { create(:conversation, account: account, contact: contact) }
  let(:call) do
    create(:call, account: account, conversation: conversation, contact: contact, provider: :aircall,
                  accepted_by_agent: agent, started_at: Time.current)
  end

  it 'returns nil without any signal' do
    expect(described_class.new(call: call).resolve).to be_nil
  end

  it 'uses the agent role configured in the account settings' do
    account.update!(settings: account.settings.to_h.merge('call_analysis_agent_roles' => { agent.id.to_s => 'asesor' }))

    expect(described_class.new(call: call).resolve).to eq('asesor')
  end

  it 'ignores invalid configured roles' do
    account.update!(settings: account.settings.to_h.merge('call_analysis_agent_roles' => { agent.id.to_s => 'gerente' }))

    expect(described_class.new(call: call).resolve).to be_nil
  end

  context 'when a previous appointment already happened' do
    before do
      earlier = create(:call, account: account, conversation: conversation, contact: contact, provider: :aircall)
      create(:call_analysis, call: earlier, account: account, outcome_type: 'cita', outcome_at: 2.days.ago)
    end

    it 'says asesor for agents without a configured role (temporal rule)' do
      expect(described_class.new(call: call).resolve).to eq('asesor')
    end

    it 'keeps the configured role of the person, which is fixed' do
      account.update!(settings: account.settings.to_h.merge('call_analysis_agent_roles' => { agent.id.to_s => 'setter' }))
      resolver = described_class.new(call: call)

      expect(resolver.resolve).to eq('setter')
      expect(resolver.fixed_role).to eq('setter')
    end
  end

  it 'has no fixed role for agents without configuration' do
    expect(described_class.new(call: call).fixed_role).to be_nil
  end
end
