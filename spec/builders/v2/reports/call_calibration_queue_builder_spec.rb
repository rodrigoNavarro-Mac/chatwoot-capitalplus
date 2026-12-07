require 'rails_helper'

describe V2::Reports::CallCalibrationQueueBuilder do
  let(:account) { create(:account) }

  it 'returns a varied sample of unreviewed analyses without repeating calls' do
    cita = create(:call_analysis, account: account, conversation_status: 'real', outcome_type: 'cita')
    voicemail = create(:call_analysis, account: account, conversation_status: 'voicemail')
    reviewed = create(:call_analysis, account: account, conversation_status: 'real', outcome_type: 'cita')
    CallAnalysisReview.create!(account: account, call_analysis: reviewed)

    rows = described_class.new(account: account).build

    expect(rows.pluck(:call_analysis_id)).to contain_exactly(cita.id, voicemail.id)
    expect(rows.find { |r| r[:call_analysis_id] == cita.id }[:bucket]).to eq('cita')
  end
end
