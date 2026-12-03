require 'rails_helper'

describe CallAnalysis::RescoreService do
  let(:account) { create(:account) }
  let(:stages) { CallAnalysis::ScorecardConfig.stage_keys('setter').index_with { { 'score' => 60, 'evidence' => 'x' } } }

  it 'recomputes outdated scorecards from the stored LLM stage scores without calling the LLM' do
    analysis = create(:call_analysis, account: account, scorecard_config_version: 'old',
                                      scorecard: { 'total_score' => 10.0 }, llm_raw_response: { 'scorecard_stages' => stages })
    current = create(:call_analysis, account: account, scorecard_config_version: CallAnalysis::ScorecardConfig::VERSION,
                                     scorecard: { 'total_score' => 10.0 }, llm_raw_response: { 'scorecard_stages' => stages })

    expect(described_class.new(scope: CallAnalysis.all).perform).to eq(1)
    expect(analysis.reload.total_score).to eq(60.0)
    expect(analysis.scorecard_config_version).to eq(CallAnalysis::ScorecardConfig::VERSION)
    expect(current.reload.total_score).to eq(10.0)
  end

  it 'skips analyses without stage scores (no conversation)' do
    create(:call_analysis, account: account, scorecard_config_version: 'old', role: nil, scorecard: {}, llm_raw_response: {})

    expect(described_class.new(scope: CallAnalysis.all).perform).to eq(0)
  end
end
