require 'rails_helper'

RSpec.describe CallAnalysis::RetryFailedAnalysesJob, type: :job do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }

  def aircall_call(**attrs)
    create(:call, account: account, conversation: conversation, provider: :aircall, status: 'completed', **attrs)
  end

  before { allow(CallAnalysis).to receive(:available_for?).and_return(true) }

  it 'retries generic failures only below the default attempt limit' do
    retried = create(:call_analysis, call: aircall_call, account: account, status: 'failed', attempts: 4)
    create(:call_analysis, call: aircall_call, account: account, status: 'failed', attempts: 5)

    expect { described_class.perform_now }.to have_enqueued_job(CallAnalysis::AnalyzeJob).with(retried.call_id).exactly(:once)
  end

  it 'keeps retrying transcription provider errors for longer' do
    record = create(:call_analysis, call: aircall_call, account: account, status: 'failed', error_step: 'transcription_error', attempts: 20)

    expect { described_class.perform_now }.to have_enqueued_job(CallAnalysis::AnalyzeJob).with(record.call_id)
  end

  it 'enqueues completed calls that never got an analysis row (silent pipeline failures)' do
    orphan = aircall_call(created_at: 3.hours.ago)
    aircall_call(created_at: 10.minutes.ago) # todavía dentro del margen normal del pipeline
    aircall_call(created_at: 10.days.ago)
    create(:call, account: account, conversation: conversation, provider: :aircall, status: 'no_answer', created_at: 3.hours.ago)

    expect { described_class.perform_now }.to have_enqueued_job(CallAnalysis::AnalyzeJob).with(orphan.id).exactly(:once)
  end

  it 'skips orphan calls of accounts without call intelligence available' do
    allow(CallAnalysis).to receive(:available_for?).and_return(false)
    aircall_call(created_at: 3.hours.ago)

    expect { described_class.perform_now }.not_to have_enqueued_job(CallAnalysis::AnalyzeJob)
  end
end
