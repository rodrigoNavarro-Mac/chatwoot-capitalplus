# Decide, ANTES de gastar el LLM, si una llamada transcrita tuvo una conversación real. Las que no
# (buzón de voz, el agente dejando un mensaje sin respuesta, llamadas de unas pocas palabras) se
# guardan solo como contactabilidad, sin scorecard. Medido en prod 2026-12-03: 762 de 918 análisis
# salían "sin_avance" y los recados en buzón (un solo lado) salían con confianza media y score ~10,
# hundiendo el promedio del setter a 12.7/100.
#
# Puro Ruby y conservador: ante la duda deja pasar la llamada al LLM, que sigue pudiendo marcar
# confianza baja.
class CallAnalysis::ConversationGate
  # Frases de contestadora de operador y del filtro de llamadas del celular (call screening de
  # Android/iPhone: "si dejas tu nombre y el motivo de tu llamada, revisaré si esta persona está
  # disponible" — 37 de 51 llamadas "sin lectura" en prod, 2026-12-07). No aparecen en una
  # conversación normal.
  VOICEMAIL_PHRASES = [
    'buzon de voz', 'despues del tono', 'deje su mensaje', 'deja tu mensaje', 'grabe su mensaje', 'grabe tu mensaje',
    'deje un mensaje', 'deja un mensaje', 'dejar el mensaje', 'tecla gato', 'marque la tecla',
    'el numero que usted marco', 'la persona que usted llama', 'el usuario que usted llama',
    'fuera del area de servicio', 'no se encuentra disponible en este momento', 'servicio de mensajeria',
    'motivo de tu llamada', 'motivo de su llamada', 'revisare si esta persona', 'permanece en la linea',
    'esta persona no esta disponible'
  ].freeze
  MIN_TOTAL_WORDS = 12
  MIN_CONTACT_WORDS = 6
  # Palabras que el contacto dijo FUERA de los segmentos de la máquina. Menos que esto con una frase
  # de contestadora = buzón. Se cuentan palabras y no cambios de turno porque la diarización parte la
  # voz de la máquina en pedazos ("Por" / "favor,") y eso parecía diálogo (CA#2169).
  MIN_HUMAN_CONTACT_WORDS = 8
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
    return false if segments.none? { |seg| machine?(seg) }
    return word_count(segments) <= MAX_VOICEMAIL_WORDS_WITHOUT_TURNS unless diarized?

    # Si tras el filtro de llamadas sí contesta una persona (CA#2418), el contacto habla y no es buzón.
    human_contact = segments.reject { |seg| seg[:role_hint] == 'agent' || machine?(seg) }
    word_count(human_contact) < MIN_HUMAN_CONTACT_WORDS
  end

  def machine?(seg)
    text = normalize(seg[:text])
    VOICEMAIL_PHRASES.any? { |phrase| text.include?(phrase) }
  end

  # Solo con diarización real se puede afirmar que el contacto no habló.
  def one_sided?
    return false unless diarized?

    word_count(segments.reject { |seg| seg[:role_hint] == 'agent' }) < MIN_CONTACT_WORDS
  end

  def diarized?
    segments.all? { |seg| seg[:role_hint].present? }
  end

  def word_count(list)
    list.sum { |seg| seg[:text].to_s.split.size }
  end

  def normalize(text)
    I18n.transliterate(text.to_s).downcase.gsub(/[^a-z0-9\s]/, ' ').squeeze(' ')
  end
end
