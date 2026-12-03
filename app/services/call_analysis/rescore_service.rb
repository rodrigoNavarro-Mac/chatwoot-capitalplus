# Recalcula el scorecard de análisis ya guardados con los pesos/umbrales ACTUALES de
# config/call_scorecards.yml, sin volver a llamar al LLM: reusa los sub-scores por etapa que el
# modelo devolvió (llm_raw_response['scorecard_stages']). Usado por
# `bin/rails chatwoot:rescore_call_analyses` después de ajustar pesos.
class CallAnalysis::RescoreService
  def initialize(scope:)
    @scope = scope
  end

  # Devuelve cuántos análisis cambiaron de versión de config.
  def perform
    rescored = 0
    candidates.find_each do |analysis|
      analysis.update_columns(scorecard: scorecard_for(analysis), scorecard_config_version: CallAnalysis::ScorecardConfig::VERSION) # rubocop:disable Rails/SkipsModelValidations -- solo el cálculo derivado, sin tocar updated_at
      rescored += 1
    end
    rescored
  end

  private

  attr_reader :scope

  def candidates
    scope.completed_scope
         .where.not(role: nil)
         .where.not(scorecard_config_version: CallAnalysis::ScorecardConfig::VERSION)
         .where("llm_raw_response ? 'scorecard_stages'")
  end

  def scorecard_for(analysis)
    stages = analysis.llm_raw_response['scorecard_stages'].to_h.transform_values { |value| value.is_a?(Hash) ? value['score'] : value }
    CallAnalysis::ScorecardCalculator.new(role: analysis.role, stage_scores: stages).calculate
  end
end
