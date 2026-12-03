# Nota que se inyecta en el prompt de CallAnalysis::StructuredAnalysisLlmService según de dónde salió
# la transcripción, para que el LLM sepa cuánto confiar en las etiquetas de hablante.
class CallAnalysis::DiarizationNote
  # Sin Aircall AI (add-on no contratado) la transcripción cae a Whisper, que no diariza — un solo
  # bloque de texto (transcript_source: whisper_fallback), o un intento de dividirlo en turnos
  # agente/contacto ADIVINADOS por otro LLM (whisper_fallback_llm_split, ver
  # CallAnalysis::TranscriptSpeakerSplitService — no diarización real de audio). En ningún caso hay
  # certeza real de quién dijo qué, así que el checkeo es por transcript_source, NO por cantidad de
  # segmentos (con la división estimada, size > 1 ya no implica diarización real).
  def self.for(call)
    new(call).text
  end

  def initialize(call)
    @call = call
  end

  def text
    return '' if call.transcript_source == 'aircall_ai'
    return diarized_audio_note if call.transcript_source == Crm::Aircall::DiarizedTranscriptionService::SOURCE

    base = 'NOTA: esta transcripción NO viene diarizada por Aircall — '
    base += if call.transcript_source == 'whisper_fallback_llm_split'
              'los turnos agente/contacto son una ADIVINANZA de otro LLM a partir del texto plano, no una separación real de audio. '
            else
              'es un solo bloque de texto sin separar agente/contacto. '
            end
    "#{base}Infiere quién es el agente y quién el contacto por el contexto, y baja tu " \
      '"confidence" si la atribución de una cita clave es ambigua.'
  end

  private

  attr_reader :call

  # Diarización real de audio: turnos y segundos confiables. Lo único inferido es qué hablante es
  # el agente (ver CallAnalysis::SpeakerRoleIdentifierService).
  def diarized_audio_note
    if Array(call.transcript_segments).any? { |seg| seg['role_hint'].blank? }
      return 'NOTA: la transcripción separa hablantes por audio (Hablante A, B…), pero no se pudo determinar cuál es ' \
             'el agente — infiérelo por el contexto y baja tu "confidence" si queda ambiguo.'
    end

    'NOTA: la transcripción separa hablantes por audio, con segundos reales. Las etiquetas Agente/Cliente se ' \
      'asignaron por contenido — si un turno etiquetado contradice claramente su rol, dilo en "confidence_reason".'
  end
end
