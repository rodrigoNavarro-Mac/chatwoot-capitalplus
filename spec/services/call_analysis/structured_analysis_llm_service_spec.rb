require 'rails_helper'

describe CallAnalysis::StructuredAnalysisLlmService do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }
  let(:call) do
    create(:call, account: account, conversation: conversation, provider: :aircall, started_at: Time.current,
                  transcript_segments: [{ 'speaker' => 'Agente', 'text' => 'Hola' }])
  end
  let(:mock_chat) { instance_double(RubyLLM::Chat) }
  let(:llm_json) { { 'role' => nil, 'conversation_type' => 'prospeccion_inicial', 'confidence' => 'medium', 'outcome_type' => 'cita' } }

  before do
    allow(RubyLLM).to receive(:chat).and_return(mock_chat)
    %i[with_temperature with_provider_options with_thinking add_message with_instructions].each do |method|
      allow(mock_chat).to receive(method).and_return(mock_chat)
    end
    allow(mock_chat).to receive(:ask).and_return(instance_double(RubyLLM::Message, content: llm_json.to_json))
  end

  def analyze(role_hint)
    described_class.new(account: account, call: call, project_name: 'Fuego', role_hint: role_hint, metrics: {}).generate
  end

  it 'uses the role hint when the model leaves role empty instead of failing the analysis' do
    result = analyze('asesor')

    expect(result['role']).to eq('asesor')
    expect(result['role_confidence_note']).to include('pista de rol')
  end

  it 'defaults to setter without a hint' do
    expect(analyze(nil)['role']).to eq('setter')
  end
end
