# Calcula el score total ponderado a partir de los sub-scores por etapa que devuelve el LLM (ver
# CallAnalysis::StructuredAnalysisLlmService) — el LLM nunca calcula el total, así que cambiar
# pesos/umbrales (config/call_scorecards.yml) solo requiere volver a correr esta clase, no
# re-llamar al modelo (ver CallAnalysis::RescoreService).
#
# Prompt v3+: una etapa con score nil "no aplica" a esta llamada (ej. el lead pidió que le marquen
# después) y se excluye, repartiendo su peso entre las que sí aplican. Una etapa AUSENTE sigue
# contando como 0 (el LLM no la reportó). Si las etapas que aplican pesan menos de
# MIN_APPLICABLE_WEIGHT no hay lectura: una llamada de 30 s no puede salir "sólido" por saludar bien.
class CallAnalysis::ScorecardCalculator
  MIN_APPLICABLE_WEIGHT = 0.4

  def initialize(role:, stage_scores:)
    @role = role.to_s
    @stage_scores = stage_scores.symbolize_keys
    @weights = CallAnalysis::ScorecardConfig.weights(role)
    @thresholds = CallAnalysis::ScorecardConfig.thresholds(role)
  end

  # { stage_scores:, weights_used:, not_applicable:, applicable_weight:, total_score:, reading: }
  def calculate
    return empty_result if weights.blank?

    applicable = weights.reject { |stage, _| not_applicable?(stage) }
    applicable_weight = applicable.values.sum
    base = { stage_scores: stage_scores, weights_used: weights, not_applicable: weights.keys - applicable.keys,
             applicable_weight: applicable_weight.round(2) }
    return base.merge(total_score: nil, reading: nil) if applicable_weight < MIN_APPLICABLE_WEIGHT

    total = weighted_average(applicable, applicable_weight)
    base.merge(total_score: total.round(1), reading: reading_for(total))
  end

  private

  attr_reader :role, :stage_scores, :weights, :thresholds

  def weighted_average(applicable, applicable_weight)
    applicable.sum { |stage, weight| stage_scores.fetch(stage, 0).to_f * weight } / applicable_weight
  end

  def not_applicable?(stage)
    stage_scores.key?(stage) && stage_scores[stage].nil?
  end

  def empty_result
    { stage_scores: stage_scores, weights_used: {}, total_score: nil, reading: nil }
  end

  def reading_for(total)
    return 'solido' if total >= thresholds.fetch(:solido, 80)
    return 'coaching' if total >= thresholds.fetch(:coaching, 60)

    'critico'
  end
end
