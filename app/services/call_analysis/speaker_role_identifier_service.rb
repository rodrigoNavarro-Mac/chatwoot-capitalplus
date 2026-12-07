# Decide cuál de los hablantes anónimos ("A", "B"…) de una transcripción diarizada es el agente
# (ver Crm::Aircall::DiarizedTranscriptionService). Primero intenta una regla determinística
# barata: el agente casi siempre se presenta al inicio ("habla Eunice Vázquez del desarrollo
# Fuego", "me estoy comunicando…"). Solo si la regla no da un ganador único pregunta a un LLM con
# los primeros turnos. Devuelve nil si tampoco el LLM puede decidir: los segmentos quedan sin
# role_hint y las métricas que dependen de él degradan a nil en vez de inventar.
class CallAnalysis::SpeakerRoleIdentifierService < Llm::BaseAiService
  INTRO_TURNS = 4
  LLM_TURNS = 14
  AGENT_PHRASES = [
    'me estoy comunicando', 'me comunico', 'te llamo', 'le llamo', 'te marco', 'le marco', 'mi nombre es',
    'solicitaste informacion', 'solicito informacion', 'nuestro desarrollo', 'nuestros lotes', 'del desarrollo',
    'dando seguimiento', 'te hablo de', 'le hablo de'
  ].freeze

  # fragment: true = un tramo intermedio de una llamada larga (ver
  # Crm::Aircall::DiarizedTranscriptionService#agent_speakers_by_window). Ahí no hay presentación, así
  # que la regla de presentación no aplica (el cliente puede decir "gracias, Eunice") y se usa el LLM.
  def initialize(call:, turns:, fragment: false)
    super()
    @call = call
    @turns = turns
    @fragment = fragment
  end

  def agent_speaker
    speakers = turns.pluck(:speaker).uniq
    return nil if speakers.empty?
    return llm_agent_speaker(speakers) if fragment

    heuristic_agent_speaker(speakers) || llm_agent_speaker(speakers)
  end

  private

  attr_reader :call, :turns, :fragment

  def heuristic_agent_speaker(speakers)
    scores = speakers.index_with { |speaker| intro_score(speaker) }
    best = scores.values.max
    return nil unless best.positive?

    winners = scores.select { |_speaker, score| score == best }.keys
    winners.one? ? winners.first : nil
  end

  def intro_score(speaker)
    text = normalize(turns.select { |t| t[:speaker] == speaker }.first(INTRO_TURNS).pluck(:text).join(' '))
    name_hits = agent_name_tokens.count { |token| text.include?(token) } * 2
    phrase_hits = AGENT_PHRASES.count { |phrase| text.include?(phrase) }
    project_hit = project_token.present? && text.include?(project_token) ? 1 : 0
    name_hits + phrase_hits + project_hit
  end

  # Tokens del nombre del agente de 4+ letras — la transcripción a veces deforma el nombre de pila
  # ("Ulisca" por "Eunice") pero conserva el apellido, así que cualquier token cuenta.
  def agent_name_tokens
    @agent_name_tokens ||= normalize(call.accepted_by_agent&.name).split(/\s+/).select { |token| token.length >= 4 }
  end

  def project_token
    @project_token ||= normalize(call.inbox&.name).split(/\s+/).find { |token| token.length >= 4 }
  end

  def normalize(text)
    I18n.transliterate(text.to_s).downcase.gsub(/[^a-z0-9\s]/, ' ').squeeze(' ').strip
  end

  def llm_agent_speaker(speakers)
    response = json_chat.with_instructions(system_prompt).ask(llm_transcript)
    answer = JSON.parse(sanitize_json_response(response.content))['agent_speaker']
    speakers.include?(answer) ? answer : nil
  rescue RubyLLM::Error, JSON::ParserError => e
    ChatwootExceptionTracker.new(e, account: call.account).capture_exception
    nil
  end

  def llm_transcript
    turns.first(LLM_TURNS).map { |t| "#{t[:speaker]}: #{t[:text]}" }.join("\n")
  end

  def system_prompt
    <<~PROMPT
      Recibes #{fragment ? 'un fragmento intermedio' : 'el inicio'} de una llamada telefónica de ventas inmobiliarias, con hablantes etiquetados
      por letra (A, B, ...). El agente de la inmobiliaria se llama "#{call.accepted_by_agent&.name}" y
      llama por el desarrollo "#{call.inbox&.name}". El agente suele presentarse, decir de qué
      desarrollo llama, hacer preguntas de calificación y ofrecer agendar una visita. El otro
      hablante es el cliente/lead, o una contestadora automática.
      Responde ÚNICAMENTE con JSON: {"agent_speaker": "<letra del agente>"} o
      {"agent_speaker": null} si ninguno de los hablantes es claramente el agente.
    PROMPT
  end
end
