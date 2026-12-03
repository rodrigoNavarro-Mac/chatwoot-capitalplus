require 'rails_helper'

describe CallAnalysis::AgentCoachingService do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account) }
  let(:range) { 30.days.ago..Time.current }
  let(:mock_chat) { instance_double(RubyLLM::Chat) }
  let(:coaching) do
    { 'summary' => 'Abres bien.', 'strengths' => [{ 'title' => 'Apertura' }], 'improvements' => [{ 'title' => 'Agenda' }],
      'focus_next_week' => 'Proponer fecha concreta' }
  end

  before do
    allow(RubyLLM).to receive(:chat).and_return(mock_chat)
    %i[with_temperature with_provider_options with_thinking add_message with_instructions].each do |method|
      allow(mock_chat).to receive(method).and_return(mock_chat)
    end
    allow(mock_chat).to receive(:ask).and_return(instance_double(RubyLLM::Message, content: coaching.to_json))
  end

  def analysis(**attrs)
    create(:call_analysis, account: account, agent: agent, confidence: 'medium',
                           scorecard: { 'total_score' => 60.0, 'stage_scores' => { 'abre' => 90, 'agenda' => 20, 'califica' => nil } },
                           llm_raw_response: { 'scorecard_stages' => { 'agenda' => { 'score' => 20, 'evidence' => 'No propuso fecha' } } },
                           **attrs)
  end

  it 'refuses to coach on too few real conversations (voicemails do not count)' do
    2.times { analysis }
    analysis(confidence: 'low')

    expect(described_class.new(account: account, agent: agent, range: range).perform).to include(error: 'not_enough_calls')
    expect(RubyLLM).not_to have_received(:chat)
  end

  it 'aggregates stats and returns the LLM coaching' do
    3.times { analysis }

    result = described_class.new(account: account, agent: agent, range: range).perform

    expect(result[:conversations]).to eq(3)
    expect(result[:stats][:stage_averages]).to eq('abre' => 90.0, 'agenda' => 20.0)
    expect(result[:coaching]).to eq(coaching)
    expect(mock_chat).to have_received(:ask).with(include('No propuso fecha'))
  end
end
