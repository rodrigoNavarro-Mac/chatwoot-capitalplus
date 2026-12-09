require 'rails_helper'

RSpec.describe Captain::Developments::SendMaterialService do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:material) { { label: 'Brochure', media_name: 'Brochure Fuego', media_url: 'https://files.example.com/Brochure_vertical.pdf' } }
  let(:service) { described_class.new(conversation: conversation, material: material, sender: assistant) }

  def downloaded_file(content_type)
    file = Tempfile.new(['material', '.pdf'])
    file.write('%PDF-1.4')
    file.rewind
    file.define_singleton_method(:content_type) { content_type }
    file.define_singleton_method(:original_filename) { 'Brochure_vertical.pdf' }
    file
  end

  before { allow(conversation).to receive(:can_reply?).and_return(true) }

  it 'sends the file as an outgoing message from the assistant, named as in the inbox' do
    allow(Down).to receive(:download).and_return(downloaded_file('application/pdf'))

    expect(service.perform).to eq(:sent)
    message = conversation.messages.outgoing.last
    expect(message.sender).to eq(assistant)
    expect(message.attachments.first).to have_attributes(file_type: 'file')
    expect(message.attachments.first.file.filename.to_s).to eq('Brochure Fuego.pdf')
  end

  it 'sends images as images' do
    allow(Down).to receive(:download).and_return(downloaded_file('image/png'))

    service.perform
    expect(conversation.messages.outgoing.last.attachments.first.file_type).to eq('image')
  end

  it 'does not send when the WhatsApp window is closed' do
    allow(conversation).to receive(:can_reply?).and_return(false)
    allow(Down).to receive(:download)

    expect(service.perform).to eq(:window_closed)
    expect(Down).not_to have_received(:download)
  end

  it 'reports a failure when the file cannot be downloaded' do
    allow(Down).to receive(:download).and_raise(Down::NotFound, 'not found')

    expect(service.perform).to eq(:failed)
    expect(conversation.messages.outgoing).to be_empty
  end
end
