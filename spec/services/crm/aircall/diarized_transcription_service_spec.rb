require 'rails_helper'

describe Crm::Aircall::DiarizedTranscriptionService do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, name: 'Eunice Vazquez') }
  let(:conversation) { create(:conversation, account: account) }
  let(:call) do
    create(:call, account: account, conversation: conversation, provider: :aircall, status: 'completed', accepted_by_agent: agent)
  end
  let(:audio) { double('audio') } # rubocop:disable RSpec/VerifiedDoubles -- OpenAI::Audio se construye dentro del cliente
  let(:client) { instance_double(OpenAI::Client, audio: audio) }
  let(:identifier) { instance_double(CallAnalysis::SpeakerRoleIdentifierService, agent_speaker: 'B') }
  let(:segments) do
    [
      { 'speaker' => 'A', 'start' => 1.0, 'end' => 1.5, 'text' => ' Bueno,' },
      { 'speaker' => 'B', 'start' => 2.0, 'end' => 4.0, 'text' => ' Hola, habla Eunice' },
      { 'speaker' => 'B', 'start' => 4.1, 'end' => 9.26, 'text' => ' del desarrollo Fuego.' },
      { 'speaker' => 'A', 'start' => 10.0, 'end' => 11.0, 'text' => '   ' },
      { 'speaker' => 'A', 'start' => 11.0, 'end' => 12.0, 'text' => ' Sí, dime.' }
    ]
  end

  before do
    InstallationConfig.find_or_initialize_by(name: 'CAPTAIN_OPEN_AI_API_KEY').update!(value: 'sk-test')
    allow(OpenAI::Client).to receive(:new).and_return(client)
    allow(audio).to receive(:transcribe).and_return({ 'segments' => segments })
    allow(CallAnalysis::SpeakerRoleIdentifierService).to receive(:new).and_return(identifier)
    call.recording.attach(io: StringIO.new('AUDIO'), filename: 'call.mp3', content_type: 'audio/mpeg')
  end

  it 'merges consecutive segments per speaker into turns with real seconds and agent/contact roles' do
    expect(described_class.new(call: call).perform).to be true

    call.reload
    expect(call.transcript_source).to eq('openai_diarized')
    expect(call.transcript_segments).to eq([
                                             { 'speaker' => 'Cliente', 'role_hint' => 'external', 'start_seconds' => 1.0,
                                               'end_seconds' => 1.5, 'text' => 'Bueno,' },
                                             { 'speaker' => 'Agente', 'role_hint' => 'agent', 'start_seconds' => 2.0,
                                               'end_seconds' => 9.3, 'text' => 'Hola, habla Eunice del desarrollo Fuego.' },
                                             { 'speaker' => 'Cliente', 'role_hint' => 'external', 'start_seconds' => 11.0,
                                               'end_seconds' => 12.0, 'text' => 'Sí, dime.' }
                                           ])
    expect(call.transcript).to start_with("Cliente: Bueno,\nAgente: Hola, habla Eunice")
  end

  it 'asks OpenAI for diarized json with the diarize model' do
    described_class.new(call: call).perform

    expect(audio).to have_received(:transcribe).with(
      parameters: hash_including(model: 'gpt-4o-transcribe-diarize', response_format: 'diarized_json', chunking_strategy: 'auto')
    )
  end

  it 'keeps anonymous speaker labels without role_hint when the agent cannot be identified' do
    allow(identifier).to receive(:agent_speaker).and_return(nil)

    described_class.new(call: call).perform

    expect(call.reload.transcript_segments.pluck('speaker', 'role_hint')).to eq([['Hablante A', nil], ['Hablante B', nil], ['Hablante A', nil]])
  end

  it 'returns false without calling OpenAI when diarization is disabled' do
    stub_const('ENV', ENV.to_h.merge('CALL_DIARIZATION_ENABLED' => 'false'))

    expect(described_class.new(call: call).perform).to be false
    expect(audio).not_to have_received(:transcribe)
  end

  it 'returns false when OpenAI returns no usable segments' do
    allow(audio).to receive(:transcribe).and_return({ 'segments' => [] })

    expect(described_class.new(call: call).perform).to be false
    expect(call.reload.transcript_segments).to be_blank
  end

  it 'propagates provider errors so the caller can record them' do
    allow(audio).to receive(:transcribe).and_raise(Faraday::TooManyRequestsError, 'status 429')

    expect { described_class.new(call: call).perform }.to raise_error(Faraday::TooManyRequestsError)
  end

  context 'with a long call where the model swaps letters between audio chunks' do
    let(:segments) do
      [
        { 'speaker' => 'B', 'start' => 1.0, 'end' => 5.0, 'text' => 'Hola, habla Eunice del desarrollo Fuego.' },
        { 'speaker' => 'A', 'start' => 6.0, 'end' => 9.0, 'text' => 'Hola, sí, dime.' },
        { 'speaker' => 'B', 'start' => 100.0, 'end' => 104.0, 'text' => '¿Qué presupuesto tienes?' },
        { 'speaker' => 'A', 'start' => 250.0, 'end' => 260.0, 'text' => 'Entonces te agendo el sábado a las once.' },
        { 'speaker' => 'B', 'start' => 261.0, 'end' => 320.0, 'text' => 'Perfecto, ahí nos vemos.' }
      ]
    end
    let(:window_identifier) { instance_double(CallAnalysis::SpeakerRoleIdentifierService, agent_speaker: 'A') }

    before do
      allow(CallAnalysis::SpeakerRoleIdentifierService).to receive(:new).with(hash_including(fragment: true)).and_return(window_identifier)
    end

    it 're-identifies the agent in each later window' do
      described_class.new(call: call).perform

      expect(call.reload.transcript_segments.pluck('speaker')).to eq(%w[Agente Cliente Agente Agente Cliente])
    end
  end
end
