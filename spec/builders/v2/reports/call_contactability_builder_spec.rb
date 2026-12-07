require 'rails_helper'

describe V2::Reports::CallContactabilityBuilder do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }
  let(:range) { Time.zone.parse('2026-12-01')..Time.zone.parse('2026-12-08') }

  def attempt(time, status: 'completed', conversation_status: nil)
    call = create(:call, account: account, conversation: conversation, provider: :aircall, direction: :outgoing, status: status,
                         started_at: Time.find_zone('America/Mexico_City').parse(time))
    create(:call_analysis, call: call, account: account, conversation_status: conversation_status) if conversation_status
    call
  end

  it 'computes the share of real conversations per CDMX hour and weekday' do
    attempt('2026-12-07 13:10', conversation_status: 'real')
    attempt('2026-12-07 13:40', conversation_status: 'voicemail')
    attempt('2026-12-07 12:05', status: 'no_answer')

    result = described_class.new(account: account, range: range).build

    expect(result[:total_attempts]).to eq(3)
    expect(result[:by_hour]).to eq([{ bucket: 12, attempts: 1, conversations: 0, rate: 0.0 },
                                    { bucket: 13, attempts: 2, conversations: 1, rate: 50.0 }])
    expect(result[:by_weekday]).to eq([{ bucket: 'lun', attempts: 3, conversations: 1, rate: 33.3 }])
  end
end
