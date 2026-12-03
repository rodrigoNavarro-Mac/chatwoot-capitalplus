require 'rails_helper'

describe CallAnalysis::ReanalyzeService do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }
  let(:call) do
    create(:call, account: account, conversation: conversation, provider: :aircall, started_at: Time.zone.parse('2026-11-10 10:00'),
                  transcript: 'Hola', transcript_source: 'whisper_fallback_llm_split',
                  transcript_segments: [{ 'speaker' => 'Agente', 'text' => 'Hola' }])
  end
  let!(:analysis) { create(:call_analysis, call: call, account: account, zoho_note_status: 'sent') }
  let(:range) { { from: Time.zone.parse('2026-11-01'), to: Time.zone.parse('2026-11-30').end_of_day } }

  it 'resets the analysis and enqueues it again' do
    expect { described_class.new(account: account, **range).perform! }.to have_enqueued_job(CallAnalysis::AnalyzeJob).with(call.id)

    expect(analysis.reload.status).to eq('pending')
    expect(call.reload.transcript_segments).to be_present
  end

  it 'drops the old guessed transcript when retranscribing' do
    described_class.new(account: account, retranscribe: true, **range).perform!

    call.reload
    expect(call.transcript_segments).to be_nil
    expect(call.transcript_source).to be_nil
  end

  it 'ignores calls outside the range' do
    expect(described_class.new(account: account, from: Time.zone.parse('2026-12-01'), to: Time.current).candidates).to be_empty
  end
end
