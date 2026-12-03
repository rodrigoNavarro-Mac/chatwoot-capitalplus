require 'rails_helper'

RSpec.describe CallAnalysis::PublishZohoNoteJob, type: :job do
  it 'does not publish a second note for an analysis that already has one (reanalysis)' do
    analysis = create(:call_analysis, zoho_note_status: 'sent', zoho_note_id: '123')

    expect(Crm::Zoho::Api::NotesClient).not_to receive(:new)

    described_class.perform_now(analysis.id)
    expect(analysis.reload.zoho_note_id).to eq('123')
  end
end
