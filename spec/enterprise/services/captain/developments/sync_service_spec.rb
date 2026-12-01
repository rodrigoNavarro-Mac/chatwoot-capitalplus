require 'rails_helper'

RSpec.describe Captain::Developments::SyncService do
  let(:account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:agent_bot) do
    create(:agent_bot, :internal_flow, account: account,
                                       bot_config: { 'variables' => { 'desarrollo' => 'Amura', 'amenidades' => 'casa club' } })
  end
  let(:development) { create(:captain_development, account: account, agent_bot: agent_bot, assistant: assistant) }

  def sync
    described_class.new(development: development).perform
    development.reload
  end

  before do
    allow(Captain::Documents::ResponseBuilderJob).to receive(:perform_later)
  end

  it 'creates an available markdown document with the knowledge, without crawling' do
    expect(Captain::Documents::CrawlJob).not_to receive(:perform_later)

    sync

    document = development.document
    expect(document).to be_available
    expect(document.assistant).to eq(assistant)
    expect(document.content).to eq(development.to_knowledge_markdown)
    expect(document.external_link).to start_with('MARKDOWN:')
    expect(development).to be_sync_synced
    expect(Captain::Documents::ResponseBuilderJob).to have_received(:perform_later).with(document)
  end

  it 'updates the content when the knowledge changes, regenerating FAQs' do
    sync
    document_id = development.document_id
    development.update_columns(notes: 'Aceptamos Infonavit') # rubocop:disable Rails/SkipsModelValidations

    sync

    expect(development.document_id).to eq(document_id)
    expect(development.document.content).to include('Aceptamos Infonavit')
    expect(Captain::Documents::ResponseBuilderJob).to have_received(:perform_later).twice
  end

  it 'does nothing when the knowledge did not change' do
    sync
    sync

    expect(Captain::Documents::ResponseBuilderJob).to have_received(:perform_later).once
  end

  it 'moves the document when the assistant changes' do
    sync
    old_document_id = development.document_id
    other_assistant = create(:captain_assistant, account: account)
    development.update_columns(assistant_id: other_assistant.id) # rubocop:disable Rails/SkipsModelValidations

    sync

    expect(Captain::Document.exists?(old_document_id)).to be(false)
    expect(development.document.assistant).to eq(other_assistant)
  end

  it 'removes the document when the development is deactivated' do
    sync
    document_id = development.document_id
    development.update_columns(active: false) # rubocop:disable Rails/SkipsModelValidations

    sync

    expect(development.document_id).to be_nil
    expect(Captain::Document.exists?(document_id)).to be(false)
  end

  it 'records the error instead of raising' do
    allow_any_instance_of(Captain::Document).to receive(:ensure_within_plan_limit).and_raise(StandardError, 'limit') # rubocop:disable RSpec/AnyInstance

    expect { sync }.not_to raise_error
    expect(development).to be_sync_failed
    expect(development.last_sync_error).to eq('limit')
  end
end
