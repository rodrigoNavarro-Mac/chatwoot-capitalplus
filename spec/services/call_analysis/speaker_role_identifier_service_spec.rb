require 'rails_helper'

describe CallAnalysis::SpeakerRoleIdentifierService do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account, name: 'Fuego') }
  let(:agent) { create(:user, account: account, name: 'Eunice Vázquez') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:call) do
    create(:call, account: account, conversation: conversation, inbox: inbox, provider: :aircall, accepted_by_agent: agent)
  end
  let(:mock_chat) { instance_double(RubyLLM::Chat) }

  before do
    allow(RubyLLM).to receive(:chat).and_return(mock_chat)
    %i[with_temperature with_provider_options with_thinking add_message with_instructions].each do |method|
      allow(mock_chat).to receive(method).and_return(mock_chat)
    end
  end

  def turns(*pairs)
    pairs.map { |speaker, text| { speaker: speaker, text: text } }
  end

  it 'picks the speaker who introduces themselves, even when the first name is mistranscribed' do
    result = described_class.new(call: call, turns: turns(['A', 'Bueno, sí.'],
                                                          ['B', 'Hola Norma, habla Ulisca Vázquez de Fuego.'],
                                                          %w[A Hola])).agent_speaker

    expect(result).to eq('B')
    expect(RubyLLM).not_to have_received(:chat)
  end

  it 'asks the LLM when the intro gives no clear winner' do
    allow(mock_chat).to receive(:ask).and_return(instance_double(RubyLLM::Message, content: '{"agent_speaker": "A"}'))

    result = described_class.new(call: call, turns: turns(%w[A Bueno], ['B', '¿Quién habla?'])).agent_speaker

    expect(result).to eq('A')
  end

  it 'returns nil when the LLM answers a speaker that does not exist' do
    allow(mock_chat).to receive(:ask).and_return(instance_double(RubyLLM::Message, content: '{"agent_speaker": "C"}'))

    expect(described_class.new(call: call, turns: turns(%w[A Bueno], %w[B Hola])).agent_speaker).to be_nil
  end

  it 'returns nil when the LLM fails' do
    allow(mock_chat).to receive(:ask).and_raise(RubyLLM::Error, 'boom')

    expect(described_class.new(call: call, turns: turns(%w[A Bueno], %w[B Hola])).agent_speaker).to be_nil
  end
end
