require 'rails_helper'

RSpec.describe Captain::Tools::SendMaterialTool, type: :model do
  let(:account) { create(:account) }
  let(:assistant) { create(:captain_assistant, account: account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:tool) { described_class.new(assistant) }
  let(:tool_context) { Struct.new(:state).new({ conversation: { id: conversation.id } }) }
  let(:send_service) { instance_double(Captain::Developments::SendMaterialService, perform: :sent) }

  before do
    create(:whatsapp_template_inbox_assignment, account: account, inbox: inbox, template_name: 'wa_segundo_intento',
                                                media_url: 'https://files.example.com/brochure.pdf', media_name: 'Brochure Fuego')
    create(:captain_development, account: account, assistant: assistant, inbox: inbox,
                                 agent_bot: create(:agent_bot, :internal_flow, account: account),
                                 agent_materials: [{ label: 'Brochure', template_name: 'wa_segundo_intento' }])
    allow(Captain::Developments::SendMaterialService).to receive(:new).and_return(send_service)
  end

  it 'lists the authorized materials in its description' do
    expect(tool.description).to include('Available materials: Brochure.')
  end

  it 'is offered to the assistant only when its development has materials' do
    expect(assistant.send(:agent_tools).map(&:class)).to include(described_class)
  end

  it 'sends the file of the template configured in the inbox' do
    result = tool.perform(tool_context, material: 'brochure')

    expect(Captain::Developments::SendMaterialService).to have_received(:new)
      .with(conversation: conversation, sender: assistant,
            material: hash_including(label: 'Brochure', media_url: 'https://files.example.com/brochure.pdf'))
    expect(result).to include('Brochure sent')
  end

  it 'refuses materials that are not authorized' do
    expect(tool.perform(tool_context, material: 'Precios')).to include('is not available')
    expect(Captain::Developments::SendMaterialService).not_to have_received(:new)
  end
end
