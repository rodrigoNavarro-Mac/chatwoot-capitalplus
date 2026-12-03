# Reencola los análisis en `failed` con intentos por debajo del límite — cubre errores
# transitorios (timeout de Aircall, rate limit del LLM) sin intervención manual. No usa
# `retry_on` de ActiveJob a propósito: eso escondería el fallo hasta agotar reintentos sin dejarlo
# visible en la cola de revisión (ver CallAnalysis.needs_review) mientras tanto.
#
# También barre llamadas "huérfanas": completadas, con más de ORPHAN_GRACE de antigüedad y sin
# fila de análisis. Pasa cuando RecordingAndTranscriptJob truena antes de encolar AnalyzeJob —
# confirmado 2026-12-03: 289 llamadas sin análisis desde el 23/11 por un 429 de OpenAI, invisibles
# para la cola de revisión porque no existía la fila.
class CallAnalysis::RetryFailedAnalysesJob < ApplicationJob
  queue_as :scheduled_jobs

  MAX_ATTEMPTS = 5
  # Un fallo del proveedor de transcripción (sin saldo, caída) puede durar días; reintentar cuesta
  # casi nada porque falla al instante, así que se aguanta ~2 días de reintentos horarios.
  MAX_TRANSCRIPTION_ATTEMPTS = 48
  ORPHAN_GRACE = 1.hour
  ORPHAN_LOOKBACK = 7.days

  def perform
    retryable_records.find_each { |record| CallAnalysis::AnalyzeJob.perform_later(record.call_id) }
    enqueue_orphan_calls
  end

  private

  def retryable_records
    CallAnalysis.retryable(MAX_ATTEMPTS)
                .or(CallAnalysis.where(status: 'failed', error_step: 'transcription_error')
                                .where('attempts < ?', MAX_TRANSCRIPTION_ATTEMPTS))
  end

  def enqueue_orphan_calls
    orphan_calls.distinct.pluck(:account_id).each do |account_id|
      next unless CallAnalysis.available_for?(Account.find(account_id))

      orphan_calls.where(account_id: account_id).find_each { |call| CallAnalysis::AnalyzeJob.perform_later(call.id) }
    end
  end

  def orphan_calls
    Call.aircall.where(status: 'completed')
        .where(created_at: ORPHAN_LOOKBACK.ago..ORPHAN_GRACE.ago)
        .where.missing(:call_analysis)
  end
end
