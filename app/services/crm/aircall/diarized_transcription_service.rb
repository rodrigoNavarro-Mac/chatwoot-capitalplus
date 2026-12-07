# Transcribe la grabación de una llamada de Aircall con diarización REAL de audio (OpenAI
# `gpt-4o-transcribe-diarize`, response_format `diarized_json`): separa hablantes aunque la
# grabación sea mono y devuelve segundos reales por segmento. Reemplaza como primera opción al par
# Whisper + CallAnalysis::TranscriptSpeakerSplitService, que ADIVINABA los turnos a partir del texto
# plano (confirmado en prod 2026-12-03: turnos agente/cliente invertidos, `start_seconds` = índice
# de turno, talk_ratio nil en el 100% de los análisis).
#
# El modelo etiqueta hablantes como "A", "B"… sin saber quién es quién; la asignación
# agente/contacto la hace CallAnalysis::SpeakerRoleIdentifierService. Si no logra identificarla, los
# segmentos quedan con role_hint nil y el resto del pipeline degrada igual que con Whisper.
#
# Latencia medida en prod: ~220s para 7.8 min de audio — por eso el timeout amplio (corre en Sidekiq).
class Crm::Aircall::DiarizedTranscriptionService
  DEFAULT_MODEL = 'gpt-4o-transcribe-diarize'.freeze
  REQUEST_TIMEOUT_SECONDS = 900
  # En llamadas largas el modelo procesa el audio por bloques y puede cruzar las letras A/B entre
  # bloques (CA#2124, 10 min: desde el minuto 8 los turnos del agente salían como "Cliente"). Por eso,
  # pasado LONG_CALL_SECONDS, se vuelve a decidir quién es el agente en cada ventana de WINDOW_SECONDS.
  LONG_CALL_SECONDS = 300
  WINDOW_SECONDS = 240
  SOURCE = 'openai_diarized'.freeze

  def self.enabled?
    ENV.fetch('CALL_DIARIZATION_ENABLED', 'true') != 'false'
  end

  def initialize(call:)
    @call = call
  end

  # true si quedó guardada una transcripción diarizada; false si no aplica o falló (el llamador
  # cae al fallback de Whisper). Los errores HTTP (429 sin saldo, timeouts) se propagan: así el job
  # que llama deja el fallo visible y reintentable en vez de tragárselo.
  def perform
    return false unless self.class.enabled?
    return false unless call.recording.attached?
    return false if Llm::SpeechToTextService.too_large?(call.recording.blob)

    turns = merge_into_turns(fetch_segments)
    return false if turns.blank?

    persist!(turns)
    call.account.increment_response_usage
    true
  end

  private

  attr_reader :call

  def fetch_segments
    response = call.recording.blob.open do |file|
      client.audio.transcribe(
        parameters: { model: model, file: file, response_format: 'diarized_json', chunking_strategy: 'auto', language: 'es' }
      )
    end
    Array(response['segments']).select { |seg| seg['text'].to_s.strip.present? }
  end

  # El modelo fragmenta mucho (104 segmentos en 7.8 min): se juntan los consecutivos del mismo
  # hablante en un turno, conservando el inicio del primero y el fin del último.
  def merge_into_turns(segments)
    segments.each_with_object([]) do |seg, turns|
      text = seg['text'].to_s.strip
      if turns.last && turns.last[:speaker] == seg['speaker']
        turns.last[:text] = "#{turns.last[:text]} #{text}"
        turns.last[:end_seconds] = seg['end'].to_f
      else
        turns << { speaker: seg['speaker'].to_s, start_seconds: seg['start'].to_f, end_seconds: seg['end'].to_f, text: text }
      end
    end
  end

  def persist!(turns)
    agent_by_turn = agent_speakers_by_window(turns)
    segments = turns.each_with_index.map { |turn, index| build_segment(turn, agent_by_turn[index]) }

    call.update!(
      transcript_segments: segments,
      transcript: segments.map { |seg| "#{seg['speaker']}: #{seg['text']}" }.join("\n"),
      transcript_source: SOURCE
    )
  end

  # Letra del agente para cada turno. La primera ventana usa la llamada completa (presentación del
  # agente); las siguientes se deciden por separado y, si no hay respuesta, heredan la anterior.
  def agent_speakers_by_window(turns)
    first = CallAnalysis::SpeakerRoleIdentifierService.new(call: call, turns: turns).agent_speaker
    return Array.new(turns.size, first) if turns.last[:end_seconds] < LONG_CALL_SECONDS

    current = first
    turns.chunk_while { |a, b| window(a) == window(b) }.each_with_index.flat_map do |window_turns, index|
      if index.positive?
        current = CallAnalysis::SpeakerRoleIdentifierService.new(call: call, turns: window_turns, fragment: true).agent_speaker || current
      end
      Array.new(window_turns.size, current)
    end
  end

  def window(turn)
    (turn[:start_seconds] / WINDOW_SECONDS).floor
  end

  def build_segment(turn, agent_speaker)
    label, role_hint = if agent_speaker.nil?
                         ["Hablante #{turn[:speaker]}", nil]
                       elsif turn[:speaker] == agent_speaker
                         %w[Agente agent]
                       else
                         %w[Cliente external]
                       end

    { 'speaker' => label, 'role_hint' => role_hint, 'start_seconds' => turn[:start_seconds].round(1),
      'end_seconds' => turn[:end_seconds].round(1), 'text' => turn[:text] }
  end

  def model
    ENV.fetch('CALL_TRANSCRIPTION_MODEL', DEFAULT_MODEL)
  end

  def client
    @client ||= OpenAI::Client.new(
      access_token: InstallationConfig.find_by!(name: 'CAPTAIN_OPEN_AI_API_KEY').value,
      uri_base: InstallationConfig.find_by(name: 'CAPTAIN_OPEN_AI_ENDPOINT')&.value.presence || 'https://api.openai.com/',
      request_timeout: REQUEST_TIMEOUT_SECONDS
    )
  end
end
