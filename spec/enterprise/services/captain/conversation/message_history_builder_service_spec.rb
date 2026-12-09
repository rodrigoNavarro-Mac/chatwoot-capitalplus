require 'rails_helper'

RSpec.describe Captain::Conversation::MessageHistoryBuilderService do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }

  def message_with_image(message_type, content)
    message = build(:message, conversation: conversation, account: account, inbox: inbox, message_type: message_type, content: content)
    message.attachments.build(account_id: account.id, file_type: :image, external_url: 'https://example.com/Graciasporregistro')
    message.save!
    message
  end

  it 'keeps only the text of images we sent, so a broken external link cannot break the reply' do
    message_with_image(:outgoing, 'Gracias por registrarte')
    message_with_image(:outgoing, nil)

    history = described_class.new(conversation: conversation).perform

    expect(history).to eq([
                            { content: 'Gracias por registrarte [Se envió una imagen]', role: 'assistant' },
                            { content: '[Se envió una imagen]', role: 'assistant' }
                          ])
  end

  it 'starts the history at the configured message' do
    create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :outgoing, content: '3️⃣ Hablar con un asesor')
    start = create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :incoming, content: 'Hola')
    conversation.update!(additional_attributes: { described_class::HISTORY_START_KEY => start.id })

    expect(described_class.new(conversation: conversation).perform).to eq([{ content: 'Hola', role: 'user' }])
  end

  it 'keeps the images the customer sends' do
    message_with_image(:incoming, 'Este es el lote')

    content = described_class.new(conversation: conversation).perform.first[:content]

    expect(content).to include({ type: 'image_url', image_url: { url: 'https://example.com/Graciasporregistro' } })
  end
end
