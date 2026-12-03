require 'rails_helper'

describe CallAnalysis::ScorecardCalculator do
  def uniform_scores(role, value)
    CallAnalysis::ScorecardConfig.stage_keys(role).index_with { value }
  end

  it 'reads as solido at or above the configured threshold' do
    result = described_class.new(role: 'setter', stage_scores: uniform_scores('setter', 80)).calculate

    expect(result[:total_score]).to eq(80.0)
    expect(result[:reading]).to eq('solido')
  end

  it 'reads as coaching between the two thresholds' do
    result = described_class.new(role: 'setter', stage_scores: uniform_scores('setter', 70)).calculate

    expect(result[:total_score]).to eq(70.0)
    expect(result[:reading]).to eq('coaching')
  end

  it 'reads as critico below the lower threshold' do
    result = described_class.new(role: 'setter', stage_scores: uniform_scores('setter', 50)).calculate

    expect(result[:total_score]).to eq(50.0)
    expect(result[:reading]).to eq('critico')
  end

  it 'treats a missing stage score as zero instead of raising' do
    result = described_class.new(role: 'setter', stage_scores: { abre: 100 }).calculate

    expect(result[:total_score]).to be < 100
  end

  it 'works for the asesor role with its own stage keys' do
    result = described_class.new(role: 'asesor', stage_scores: uniform_scores('asesor', 90)).calculate

    expect(result[:total_score]).to eq(90.0)
    expect(result[:reading]).to eq('solido')
  end

  context 'with stages that do not apply to the call (score nil)' do
    it 'excludes them and spreads their weight over the applicable stages' do
      scores = { abre: 90, descubre: 80, califica: nil, conecta: nil, agenda: 70, limpieza: 100 }

      result = described_class.new(role: 'setter', stage_scores: scores).calculate

      # (90*.10 + 80*.20 + 70*.25 + 100*.05) / .60
      expect(result[:total_score]).to eq(79.2)
      expect(result[:not_applicable]).to contain_exactly(:califica, :conecta)
      expect(result[:applicable_weight]).to eq(0.6)
    end

    it 'gives no reading when too little of the scorecard applies' do
      scores = { abre: 100, descubre: nil, califica: nil, conecta: nil, agenda: nil, limpieza: 100 }

      result = described_class.new(role: 'setter', stage_scores: scores).calculate

      expect(result[:total_score]).to be_nil
      expect(result[:reading]).to be_nil
    end
  end
end
