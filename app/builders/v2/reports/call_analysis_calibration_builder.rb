# Qué tanto coincide el análisis automático con la revisión humana (CallAnalysisReview), para
# ajustar prompt/pesos con evidencia y no a ojo. Agregación pura en Ruby, sin LLM.
class V2::Reports::CallAnalysisCalibrationBuilder
  RECENT_DISAGREEMENTS = 15

  def initialize(account:, range: nil, agent_id: nil)
    @account = account
    @range = range
    @agent_id = agent_id
  end

  def build
    {
      reviewed_count: reviews.size,
      fields: CallAnalysisReview::COMPARED_FIELDS.index_with { |field| field_agreement(field) },
      stage_score_mean_abs_diff: stage_score_mean_abs_diff,
      stage_applicability_disagreements: stage_applicability_disagreements,
      recent_disagreements: recent_disagreements
    }
  end

  private

  attr_reader :account, :range, :agent_id

  def reviews
    @reviews ||= begin
      scope = account.call_analysis_reviews.joins(:call_analysis).includes(:call_analysis).order(updated_at: :desc)
      scope = scope.where(call_analyses: { analyzed_at: range }) if range
      scope = scope.where(call_analyses: { agent_id: agent_id }) if agent_id.present?
      scope.to_a
    end
  end

  def field_agreement(field)
    compared = reviews.select { |review| review[field].present? }
    agreed = compared.count { |review| review[field] == review.call_analysis[field] }
    { compared: compared.size, agreed: agreed, rate: compared.empty? ? nil : (agreed * 100.0 / compared.size).round(1) }
  end

  # Diferencia absoluta promedio por etapa, solo donde ambos dieron número (ninguno "no aplica").
  def stage_score_mean_abs_diff
    stage_pairs.select { |pair| pair[:human] && pair[:llm] }
               .group_by { |pair| pair[:stage] }
               .transform_values { |pairs| (pairs.sum { |pair| (pair[:human] - pair[:llm]).abs } / pairs.size.to_f).round(1) }
  end

  # Veces que uno dijo "no aplica" y el otro calificó la etapa.
  def stage_applicability_disagreements
    stage_pairs.select { |pair| pair[:human].nil? ^ pair[:llm].nil? }.pluck(:stage).tally
  end

  def stage_pairs
    @stage_pairs ||= reviews.flat_map do |review|
      llm_scores = review.call_analysis.scorecard.to_h['stage_scores'].to_h
      review.stage_scores.map do |stage, human|
        { stage: stage, human: human&.to_f, llm: llm_scores[stage]&.to_f }
      end
    end
  end

  def recent_disagreements
    reviews.flat_map { |review| disagreements_for(review) }.first(RECENT_DISAGREEMENTS)
  end

  def disagreements_for(review)
    CallAnalysisReview::COMPARED_FIELDS.filter_map do |field|
      next if review[field].blank? || review[field] == review.call_analysis[field]

      { call_analysis_id: review.call_analysis_id, field: field, llm: review.call_analysis[field], human: review[field],
        notes: review.notes }
    end
  end
end
