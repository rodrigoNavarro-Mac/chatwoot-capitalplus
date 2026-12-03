# Decide, ANTES de gastar el LLM, si una llamada transcrita tuvo una conversación real. Las que no
# (buzón de voz, el agente dejando un mensaje sin respuesta, llamadas de unas pocas palabras) se
# guardan solo como contactabilidad, sin scorecard. Medido en prod 2026-12-03: 762 de 918 análisis
# salían "sin_avance" y los recados en buzón (un solo lado) salían con confianza media y score ~10,
# hundiendo el promedio del setter a 12.7/100.
#
# Puro Ruby y conservador: ante la duda deja pasar la llamada al LLM, que sigue pudiendo marcar
# confianza baja.
class CallAnalysis::ConversationGate
  # Frases de contestadora de operador — no aparecen en una conversación normal.
  VOICEMAIL_PHRASES = [
    'buzon de voz', 'despues del tono', 'deje su mensaje', 'deja tu mensaje', 'grabe su mensaje',
    'el numero que usted marco', 'la persona que usted llama', 'el usuario que usted llama',
    'fuera del area de servicio', 'no se encuentra disponible en este momento', 'servicio de mensajeria'
  ].freeze
  MIN_TOTAL_WORDS = 12
  MIN_CONTACT_WORDS = 6
  # Con contestadora puede haber 2-3 cambios de turno (saludo de la máquina, recado del agente);
  # una conversación real que menciona una de esas frases tiene muchos más.
  MAX_VOICEMAIL_TURN_CHANGES = 3
  MAX_VOICEMAIL_WORDS_WITHOUT_TURNS = 120

  def initialize(segments:)
    @segments = Array(segments).map(&:with_indifferent_access)
  end

  # nil si hubo conversación real; si no, 'voicemail' | 'one_sided' | 'too_short'.
  def reason
    return 'too_short' if word_count(segments) < MIN_TOTAL_WORDS
    return 'voicemail' if voicemail?
    return 'one_sided' if one_sided?

    nil
  end

  private

  attr_reader :segments

  def voicemail?
    text = normalize(segments.pluck(:text).join(' '))
    return false if VOICEMAIL_PHRASES.none? { |phrase| text.include?(phrase) }

    diarized? ? turn_changes <= MAX_VOICEMAIL_TURN_CHANGES : word_count(segments) <= MAX_VOICEMAIL_WORDS_WITHOUT_TURNS
  end

  # Solo con diarización real se puede afirmar que el contacto no habló.
  def one_sided?
    return false unless diarized?

    word_count(segments.reject { |seg| seg[:role_hint] == 'agent' }) < MIN_CONTACT_WORDS
  end

  def diarized?
    segments.all? { |seg| seg[:role_hint].present? }
  end

  def turn_changes
    segments.each_cons(2).count { |a, b| a[:speaker] != b[:speaker] }
  end

  def word_count(list)
    list.sum { |seg| seg[:text].to_s.split.size }
  end

  def normalize(text)
    I18n.transliterate(text.to_s).downcase.gsub(/[^a-z0-9\s]/, ' ').squeeze(' ')
  end
end
