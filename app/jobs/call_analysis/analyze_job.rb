# Orquesta el análisis estructurado de una llamada ya transcrita: valida precondiciones, calcula
# métricas determinísticas, llama al LLM, persiste y dispara la nota de Zoho. Idempotente por
# `call_id` (find_or_create_by!) — un reintento (manual o del cron, ver RetryFailedAnalysesJob)
# siempre actualiza la MISMA fila, nunca duplica transcripción ni análisis.
#
# Sin tabla de excepciones nueva a propósito — status/error_step/error_message/attempts en la
# propia fila + ChatwootExceptionTracker es el patrón real que ya usa este fork (ver
# Reports::GenerateOnDemandWeeklyOpsReportJob) para "excepción visible con contexto suficiente".
class CallAnalysis::AnalyzeJob < ApplicationJob
  queue_as :low

  IN_FLIGHT_WINDOW = 20.minutes

  def perform(call_id)
    call = Call.find_by(id: call_id)
    return if call.blank?

    record = find_or_create_record(call)
    return if skip?(record)

    record.update!(status: 'processing', attempts: record.attempts + 1, last_attempted_at: Time.current)

    return if fail_unless_ready!(record, call)

    analyze!(record, call)
  rescue StandardError => e
    record&.update_columns(status: 'failed', error_message: e.message) # rubocop:disable Rails/SkipsModelValidations -- solo status/error, sin re-validar el resto
    ChatwootExceptionTracker.new(e, account: call&.account).capture_exception
  end

  private

  # El barrido de huérfanas (RetryFailedAnalysesJob) y un reintento manual pueden encolar la misma
  # llamada mientras otra corrida sigue transcribiendo (la diarización tarda minutos).
  def skip?(record)
    return true if record.completed?

    record.status == 'processing' && record.last_attempted_at.present? && record.last_attempted_at > IN_FLIGHT_WINDOW.ago
  end

  def find_or_create_record(call)
    CallAnalysis.find_or_create_by!(call_id: call.id) do |record|
      record.account_id = call.account_id
      record.inbox_id = call.inbox_id
      record.agent_id = call.accepted_by_agent_id
      record.provider_call_id = call.provider_call_id
    end
  end

  # Devuelve true (y ya dejó el registro en failed) si alguna precondición mínima no se cumple —
  # ver la lista de errores mínimos del spec: grabación no disponible, transcripción fallida,
  # usuario no identificado. Antes de fallar por grabación/transcripción reintenta el fetch una vez
  # (idempotente en ambos servicios) — CONFIRMADO 2026-09-01: `call.ended` a veces llega antes de
  # que Aircall termine de subir la grabación, y sin este reintento el fallo quedaba permanente
  # aunque el cron de CallAnalysis::RetryFailedAnalysesJob reencolara este job cada hora.
  def fail_unless_ready!(record, call)
    Crm::Aircall::RecordingRefetchService.new(call: call).perform unless call.recording.attached?
    return fail_with!(record, 'recording_missing') unless call.recording.attached?

    return true if transcription_failed?(record, call)
    return fail_with!(record, 'transcript_unavailable') if call.transcript_segments.blank?

    return fail_with!(record, 'agent_unidentified') if call.accepted_by_agent.blank?

    false
  end

  # Un error del proveedor (429 sin saldo, timeout) queda como `transcription_error` con el mensaje
  # real — antes reventaba el job entero y, si venía de RecordingAndTranscriptJob, ni siquiera había
  # fila de análisis (pipeline parado del 23/11 al 03/12/2026 sin que nadie lo viera).
  def transcription_failed?(record, call)
    refetch_transcript!(call) if call.transcript_segments.blank?
    false
  rescue StandardError => e
    record.update!(status: 'failed', error_step: 'transcription_error', error_message: e.message.truncate(500))
    true
  end

  def refetch_transcript!(call)
    status = Crm::Aircall::TranscriptFetchService.new(call: call).perform
    Crm::Aircall::WhisperTranscriptFallbackService.new(call: call).perform if status == :unavailable
  end

  def fail_with!(record, step)
    record.update!(status: 'failed', error_step: step, error_message: step.to_s.humanize)
    true
  end

  def analyze!(record, call)
    metrics = Voice::ConversationMetricsCalculator.new(segments: call.transcript_segments).calculate
    resolver = CallAnalysis::RoleHintResolver.new(call: call)
    no_conversation = CallAnalysis::ConversationGate.new(segments: call.transcript_segments).reason
    return persist_no_conversation!(record, metrics, resolver.resolve, no_conversation) if no_conversation

    service = CallAnalysis::StructuredAnalysisLlmService.new(
      account: call.account, call: call, project_name: call.inbox.name, metrics: metrics,
      role: CallAnalysis::AnalysisRole.new(hint: resolver.resolve, fixed: resolver.fixed_role)
    )
    result = service.generate

    return fail_with!(record, result[:error]) if result[:error]

    persist_result!(record, metrics, result, service.model)
  end

  # Buzón / recado sin respuesta / llamada de unas palabras: queda como contactabilidad, sin LLM ni
  # scorecard. confidence 'low' a propósito: todos los reportes existentes (CallAnalysisAgentBuilder,
  # WeeklyOpsReportCallsMetrics, nota de Zoho) ya tratan 'low' como "no hubo conversación real".
  def persist_no_conversation!(record, metrics, role_hint, reason)
    record.update!(
      status: 'completed', analyzed_at: Time.current, conversation_status: reason, role: role_hint,
      conversation_type: nil, confidence: 'low', outcome_type: 'sin_avance', outcome_at: nil, intent_level: nil,
      error_step: nil, error_message: nil, qualification_map: {}, objections: [], risks: [],
      evidence: { 'contactability' => { 'issue' => true, 'notes' => reason } }, metrics: metrics, scorecard: {},
      llm_raw_response: {}, llm_model: nil, prompt_version: CallAnalysis::StructuredAnalysisLlmService::PROMPT_VERSION,
      scorecard_config_version: CallAnalysis::ScorecardConfig::VERSION
    )
    CallAnalysis::PublishZohoNoteJob.perform_later(record.id) if record.should_publish_zoho_note?
  end

  def persist_result!(record, metrics, result, llm_model)
    # El modelo reconoce contestadoras que el filtro de frases no conoce (2026-12-07: 3 de 6
    # conversaciones con confianza baja eran buzones).
    return persist_no_conversation!(record, metrics, result['role'], 'voicemail') if result['is_voicemail'] == true

    record.update!(classification_attributes(result).merge(extraction_attributes(metrics, result, llm_model)))

    CallAnalysis::PublishZohoNoteJob.perform_later(record.id) if record.should_publish_zoho_note?
    CallAnalysis::HotLeadAlertJob.perform_later(record.id) if CallAnalysis::HotLeadAlertService.applies?(record)
  end

  def classification_attributes(result)
    {
      status: 'completed',
      analyzed_at: Time.current,
      conversation_status: 'real',
      role: result['role'],
      conversation_type: result['conversation_type'],
      confidence: result['confidence'],
      outcome_type: result['outcome_type'],
      outcome_at: parse_outcome_at(result['outcome_at']),
      intent_level: result['intent_level'],
      error_step: (result['confidence'] == 'low' ? 'low_confidence' : nil)
    }
  end

  def extraction_attributes(metrics, result, llm_model)
    {
      qualification_map: result['qualification_map'] || {},
      objections: result['objections'] || [],
      risks: result['risks'] || [],
      evidence: evidence(result),
      metrics: metrics,
      scorecard: scorecard_for(result),
      llm_raw_response: result,
      llm_model: llm_model,
      prompt_version: CallAnalysis::StructuredAnalysisLlmService::PROMPT_VERSION,
      scorecard_config_version: CallAnalysis::ScorecardConfig::VERSION
    }
  end

  # Si el scorecard del rol queda sin lectura (llamada corta: confirmación, "márcame luego"), se
  # agrega el scorecard ligero "breve" en scorecard['brief']. total_score sigue nil a propósito: los
  # promedios por agente comparan solo conversaciones con scorecard completo.
  def scorecard_for(result)
    scorecard = CallAnalysis::ScorecardCalculator.new(role: result['role'], stage_scores: stage_scores(result)).calculate
    brief = result['brief_stages']
    return scorecard if scorecard[:reading].present? || !brief.is_a?(Hash)

    brief_scores = brief.transform_values { |v| v.is_a?(Hash) ? v['score'] : v }
    scorecard.merge(brief: CallAnalysis::ScorecardCalculator.new(role: 'breve', stage_scores: brief_scores).calculate)
  end

  def stage_scores(result)
    (result['scorecard_stages'] || {}).transform_values { |v| v.is_a?(Hash) ? v['score'] : v }.symbolize_keys
  end

  def evidence(result)
    {
      'role_confidence_note' => result['role_confidence_note'],
      'intent_signals' => result['intent_signals'],
      'outcome_evidence' => result['outcome_evidence'],
      'contactability' => result['contactability'],
      'presentation_quality' => result['presentation_quality']
    }.compact
  end

  def parse_outcome_at(value)
    return nil if value.blank?

    Time.zone.parse(value.to_s)
  rescue ArgumentError, TypeError
    nil
  end
end
