# Cola de revisión/errores del análisis de llamadas (ver CallAnalysis.needs_review) + botón
# "Reintentar" — reencola CallAnalysis::AnalyzeJob con la MISMA llave (call_id), nunca duplica.
# #show/#recent alimentan el modal de detalle de una llamada individual (mapa de calificación,
# objeciones con cita textual, scorecard por etapa) — usado tanto desde el reporte de Call
# Intelligence como desde la burbuja de la llamada en la conversación. #recent acepta los mismos
# filtros que V2::Reports::CallAnalysisAgentBuilder (agent_id/confidence/conversation_type/
# inbox_id/since/until) más paginación — para poder auditar TODO lo analizado, no solo un top 50
# fijo sin relación con lo que el usuario esté filtrando en el reporte.
class Api::V1::Accounts::CallAnalysesController < Api::V1::Accounts::BaseController
  include DateRangeHelper

  RESULTS_PER_PAGE = 25

  before_action :check_authorization
  before_action :fetch_call_analysis, only: [:show, :retry, :review]

  def index
    @call_analyses = Current.account.call_analyses.needs_review.order(last_attempted_at: :desc).limit(50)
  end

  def show; end

  def recent
    @call_analyses = recent_scope.page(current_page).per(RESULTS_PER_PAGE)
    @total_count = recent_scope.count
  end

  def retry
    CallAnalysis::AnalyzeJob.perform_later(@call_analysis.call_id)
    head :ok
  end

  # Revisión humana (upsert 1:1) — ver CallAnalysisReview. No cambia el análisis, alimenta #calibration.
  def review
    @review = @call_analysis.review || @call_analysis.build_review(account: Current.account)
    @review.assign_attributes(review_params.merge(reviewer: Current.user))
    @review.save!
    render json: review_json(@review)
  end

  def calibration
    render json: V2::Reports::CallAnalysisCalibrationBuilder.new(account: Current.account, range: range, agent_id: params[:agent_id]).build
  end

  # Intentos de llamada vs conversaciones reales por hora y día (CDMX).
  def contactability
    render json: V2::Reports::CallContactabilityBuilder.new(
      account: Current.account, range: range || (30.days.ago..Time.current), agent_id: params[:agent_id], inbox_id: params[:inbox_id]
    ).build
  end

  # Muestra variada de llamadas sin revisión humana, para calibrar la IA.
  def calibration_queue
    render json: V2::Reports::CallCalibrationQueueBuilder.new(account: Current.account, range: range, agent_id: params[:agent_id]).build
  end

  # Leads nuevos de Zoho (últimas 72 h) que siguen sin ninguna llamada.
  def pending_lead_calls
    render json: V2::Reports::PendingLeadCallsBuilder.new(account: Current.account, agent_id: params[:agent_id]).build
  end

  def coaching
    agent = Current.account.users.find(params.require(:agent_id))
    render json: CallAnalysis::AgentCoachingService.new(account: Current.account, agent: agent, range: range || (30.days.ago..Time.current)).perform
  end

  private

  def review_params
    permitted = params.require(:review).permit(:role, :conversation_type, :outcome_type, :intent_level, :notes, stage_scores: {})
    permitted.to_h.transform_values(&:presence).merge('stage_scores' => normalized_stage_scores(permitted[:stage_scores]))
  end

  # Solo etapas del scorecard; vacío = "no aplica" (nil), si no entero.
  def normalized_stage_scores(raw)
    valid_stages = CallAnalysis::ROLES.flat_map { |role| CallAnalysis::ScorecardConfig.stage_keys(role).map(&:to_s) }
    raw.to_h.slice(*valid_stages).transform_values { |value| value.to_s.strip.empty? ? nil : value.to_i }
  end

  def review_json(review)
    review.as_json(only: %i[id role conversation_type outcome_type intent_level stage_scores notes updated_at])
          .merge('reviewer_name' => review.reviewer&.available_name)
  end

  def check_authorization
    authorize :report, :view?
  end

  def fetch_call_analysis
    @call_analysis = Current.account.call_analyses.find(params[:id])
  end

  def recent_scope
    apply_filters(Current.account.call_analyses.completed_scope.includes(:agent)).order(analyzed_at: :desc)
  end

  def apply_filters(scope)
    scope = apply_id_filters(scope)
    scope = scope.where(confidence: params[:confidence]) if params[:confidence].present?
    scope = scope.where(conversation_type: params[:conversation_type]) if params[:conversation_type].present?
    scope = scope.where(analyzed_at: range) if range
    scope
  end

  def apply_id_filters(scope)
    scope = scope.where(agent_id: params[:agent_id]) if params[:agent_id].present?
    scope = scope.where(inbox_id: params[:inbox_id]) if params[:inbox_id].present?
    scope
  end

  def current_page
    params[:page] || 1
  end
end
