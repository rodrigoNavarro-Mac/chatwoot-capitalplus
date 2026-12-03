# Vuelve a analizar llamadas que YA tienen análisis (a diferencia de
# Crm::Aircall::CallIntelligenceBackfillService, que solo toma las que no tienen) — para aplicar un
# prompt nuevo o la transcripción diarizada a llamadas históricas. Usado por
# `bin/rails chatwoot:reanalyze_call_analyses`.
#
# Con retranscribe: true borra la transcripción vieja (Whisper + split adivinado) para que
# AnalyzeJob la rehaga con Crm::Aircall::DiarizedTranscriptionService. Los jobs se escalonan
# (STAGGER) porque la diarización tarda minutos por llamada y comparte cuota de OpenAI con Captain.
# No duplica notas en Zoho: PublishZohoNoteJob salta las que ya se enviaron.
class CallAnalysis::ReanalyzeService
  STAGGER = 20.seconds

  def initialize(account:, from:, to:, retranscribe: false)
    @account = account
    @from = from
    @to = to
    @retranscribe = retranscribe
  end

  def candidates
    account.call_analyses.joins(:call).where(status: %w[completed failed], calls: { started_at: from..to }).includes(:call)
  end

  def perform!
    queued = 0
    candidates.find_each do |analysis|
      reset_transcript!(analysis.call) if retranscribe
      analysis.update!(status: 'pending', attempts: 0, error_step: nil, error_message: nil)
      CallAnalysis::AnalyzeJob.set(wait: queued * STAGGER).perform_later(analysis.call_id)
      queued += 1
    end
    queued
  end

  private

  attr_reader :account, :from, :to, :retranscribe

  def reset_transcript!(call)
    return if call.transcript_source == Crm::Aircall::DiarizedTranscriptionService::SOURCE

    call.update!(transcript_segments: nil, transcript: nil, transcript_source: nil)
  end
end
