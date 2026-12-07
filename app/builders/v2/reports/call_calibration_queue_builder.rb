# Cola sugerida de llamadas para revisión humana (CallAnalysisReview): una muestra variada de
# análisis sin revisar, para que con ~25 revisiones la tarjeta de calibración diga dónde acierta y
# dónde falla la IA. Determinística (mismas llamadas al recargar) y sin repetir llamadas.
class V2::Reports::CallCalibrationQueueBuilder
  BUCKETS = {
    'cita' => ->(s) { s.where(conversation_status: 'real', outcome_type: 'cita') },
    'intencion_alta' => ->(s) { s.where(conversation_status: 'real', intent_level: 'alta') },
    'confianza_baja' => ->(s) { s.where(conversation_status: 'real', confidence: 'low') },
    'score_alto' => ->(s) { s.where(conversation_status: 'real').where("(scorecard->>'total_score')::float >= 70") },
    'score_bajo' => ->(s) { s.where(conversation_status: 'real').where("(scorecard->>'total_score')::float < 40") },
    'sin_conversacion' => ->(s) { s.where(conversation_status: %w[voicemail one_sided too_short]) },
    'otras' => ->(s) { s.where(conversation_status: 'real') }
  }.freeze
  PER_BUCKET = 4
  LIMIT = 25

  def initialize(account:, range: nil, agent_id: nil)
    @account = account
    @range = range
    @agent_id = agent_id
  end

  # [{ call_analysis_id:, bucket:, agent_name:, outcome_type:, conversation_status:, total_score:, duration_seconds: }]
  def build
    picked = {}
    BUCKETS.each do |bucket, filter|
      filter.call(base).where.not(id: picked.keys).order(Arel.sql('md5(call_analyses.id::text)')).limit(PER_BUCKET).each do |analysis|
        picked[analysis.id] = row(analysis, bucket)
      end
    end
    picked.values.first(LIMIT)
  end

  private

  attr_reader :account, :range, :agent_id

  def base
    scope = account.call_analyses.completed_scope.where.missing(:review).includes(:agent, :call)
    scope = scope.where(analyzed_at: range) if range
    scope = scope.where(agent_id: agent_id) if agent_id.present?
    scope
  end

  def row(analysis, bucket)
    { call_analysis_id: analysis.id, bucket: bucket, agent_name: analysis.agent&.available_name, outcome_type: analysis.outcome_type,
      conversation_status: analysis.conversation_status, total_score: analysis.total_score,
      duration_seconds: analysis.call&.duration_seconds }
  end
end
