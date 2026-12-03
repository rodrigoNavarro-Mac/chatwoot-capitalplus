require 'rails_helper'

describe V2::Reports::CallAnalysisCalibrationBuilder do
  let(:account) { create(:account) }

  def reviewed(analysis_attrs, review_attrs)
    analysis = create(:call_analysis, account: account, **analysis_attrs)
    CallAnalysisReview.create!(account: account, call_analysis: analysis, **review_attrs)
  end

  it 'measures agreement per field and stage score differences' do
    reviewed({ outcome_type: 'cita', role: 'setter', scorecard: { 'stage_scores' => { 'abre' => 80, 'califica' => 40 } } },
             { outcome_type: 'cita', role: 'setter', stage_scores: { 'abre' => 90, 'califica' => nil } })
    reviewed({ outcome_type: 'seguimiento', role: 'setter', scorecard: { 'stage_scores' => { 'abre' => 50 } } },
             { outcome_type: 'accion_sin_fecha', stage_scores: { 'abre' => 70 } })

    result = described_class.new(account: account).build

    expect(result[:reviewed_count]).to eq(2)
    expect(result[:fields]['outcome_type']).to eq(compared: 2, agreed: 1, rate: 50.0)
    expect(result[:fields]['role']).to eq(compared: 1, agreed: 1, rate: 100.0)
    expect(result[:fields]['intent_level']).to eq(compared: 0, agreed: 0, rate: nil)
    expect(result[:stage_score_mean_abs_diff]).to eq('abre' => 15.0)
    expect(result[:stage_applicability_disagreements]).to eq('califica' => 1)
    expect(result[:recent_disagreements]).to contain_exactly(
      hash_including(field: 'outcome_type', llm: 'seguimiento', human: 'accion_sin_fecha')
    )
  end

  it 'only counts reviews of the requested agent' do
    other = create(:user, account: account)
    reviewed({ agent: other }, { outcome_type: 'cita' })

    expect(described_class.new(account: account, agent_id: create(:user, account: account).id).build[:reviewed_count]).to eq(0)
  end
end
