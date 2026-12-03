require 'rails_helper'

describe Crm::Aircall::WhisperTranscriptFallbackService do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }
  let(:call) do
    create(:call, account: account, conversation: conversation, provider: :aircall, status: 'completed', duration_seconds: 42)
  end

  before do
    allow(Llm::SpeechToTextService).to receive(:available_for?).and_return(true)
    allow(Crm::Aircall::DiarizedTranscriptionService).to receive(:new)
      .and_return(instance_double(Crm::Aircall::DiarizedTranscriptionService, perform: false))
  end

  def attach_recording!
    call.recording.attach(io: StringIO.new('AUDIO'), filename: 'call.wav', content_type: 'audio/wav')
  end

  it 'wraps the plain Whisper transcript in a single undiarized segment when the speaker split fails' do
    attach_recording!
    allow(Llm::SpeechToTextService).to receive(:too_large?).and_return(false)
    allow(Llm::SpeechToTextService).to receive(:new).and_return(instance_double(Llm::SpeechToTextService, perform: 'Hola, buenas tardes'))
    allow(CallAnalysis::TranscriptSpeakerSplitService).to receive(:new).and_return(instance_double(CallAnalysis::TranscriptSpeakerSplitService,
                                                                                                   perform: false))

    result = described_class.new(call: call).perform

    expect(result).to be true
    call.reload
    expect(call.transcript).to eq('Hola, buenas tardes')
    expect(call.transcript_source).to eq('whisper_fallback')
    expect(call.transcript_segments).to eq([
                                             { 'speaker' => 'Transcripción', 'role_hint' => nil, 'start_seconds' => 0,
                                               'end_seconds' => 42, 'text' => 'Hola, buenas tardes' }
                                           ])
  end

  it 'attempts a best-effort speaker split after transcribing' do
    attach_recording!
    allow(Llm::SpeechToTextService).to receive(:too_large?).and_return(false)
    allow(Llm::SpeechToTextService).to receive(:new).and_return(instance_double(Llm::SpeechToTextService, perform: 'Hola, buenas tardes'))
    split_double = instance_double(CallAnalysis::TranscriptSpeakerSplitService)
    expect(CallAnalysis::TranscriptSpeakerSplitService).to receive(:new).with(call: call).and_return(split_double)
    expect(split_double).to receive(:perform)

    described_class.new(call: call).perform
  end

  it 'uses the diarized transcription and skips Whisper when it succeeds' do
    attach_recording!
    allow(Llm::SpeechToTextService).to receive(:too_large?).and_return(false)
    allow(Crm::Aircall::DiarizedTranscriptionService).to receive(:new)
      .and_return(instance_double(Crm::Aircall::DiarizedTranscriptionService, perform: true))

    expect(Llm::SpeechToTextService).not_to receive(:new)
    expect(described_class.new(call: call).perform).to be true
  end

  it 'falls back to Whisper when the diarization request fails' do
    attach_recording!
    allow(Llm::SpeechToTextService).to receive(:too_large?).and_return(false)
    diarized = instance_double(Crm::Aircall::DiarizedTranscriptionService)
    allow(diarized).to receive(:perform).and_raise(Faraday::TimeoutError)
    allow(Crm::Aircall::DiarizedTranscriptionService).to receive(:new).and_return(diarized)
    allow(Llm::SpeechToTextService).to receive(:new).and_return(instance_double(Llm::SpeechToTextService, perform: 'Hola'))
    allow(CallAnalysis::TranscriptSpeakerSplitService).to receive(:new)
      .and_return(instance_double(CallAnalysis::TranscriptSpeakerSplitService, perform: false))

    expect(described_class.new(call: call).perform).to be true
    expect(call.reload.transcript_source).to eq('whisper_fallback')
  end

  it 'is a no-op when segments are already present' do
    call.update!(transcript_segments: [{ 'speaker' => 'x', 'text' => 'y', 'start_seconds' => 0 }])

    expect(Llm::SpeechToTextService).not_to receive(:new)

    expect(described_class.new(call: call).perform).to be true
  end

  it 'returns false when there is no recording attached' do
    expect(described_class.new(call: call).perform).to be false
  end

  it 'returns false when transcription is unavailable for the account' do
    attach_recording!
    allow(Llm::SpeechToTextService).to receive(:available_for?).and_return(false)

    expect(described_class.new(call: call).perform).to be false
  end

  it 'returns false when the recording exceeds the size limit' do
    attach_recording!
    allow(Llm::SpeechToTextService).to receive(:too_large?).and_return(true)

    expect(Llm::SpeechToTextService).not_to receive(:new)
    expect(described_class.new(call: call).perform).to be false
  end
end
