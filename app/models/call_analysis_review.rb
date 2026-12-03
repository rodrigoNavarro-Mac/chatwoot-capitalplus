# == Schema Information
#
# Table name: call_analysis_reviews
#
#  id                :bigint           not null, primary key
#  conversation_type :string
#  intent_level      :string
#  notes             :text
#  outcome_type      :string
#  role              :string
#  stage_scores      :jsonb            not null
#  created_at        :datetime         not null
#  updated_at        :datetime         not null
#  account_id        :bigint           not null
#  call_analysis_id  :bigint           not null
#  reviewer_id       :bigint
#
# Indexes
#
#  index_call_analysis_reviews_on_account_id_and_created_at  (account_id,created_at)
#  index_call_analysis_reviews_on_call_analysis_id           (call_analysis_id) UNIQUE
#
# Revisión humana de un CallAnalysis (1:1): lo que un supervisor considera correcto para la
# clasificación y los sub-scores por etapa. NO sobreescribe el análisis — sirve para medir qué tanto
# coincide el LLM con el criterio humano (V2::Reports::CallAnalysisCalibrationBuilder) y decidir si
# ajustar prompt o pesos con evidencia. config/call_scorecards.yml lo pedía desde el inicio ("sujeto
# a ajuste tras comparar el análisis automático contra revisión humana").
#
# stage_scores: { "etapa" => 0..100 | nil } — nil = el revisor considera que la etapa no aplica.
class CallAnalysisReview < ApplicationRecord
  COMPARED_FIELDS = %w[role conversation_type outcome_type intent_level].freeze

  belongs_to :account
  belongs_to :call_analysis
  belongs_to :reviewer, class_name: 'User', optional: true

  validates :call_analysis_id, uniqueness: true
  validates :role, inclusion: { in: CallAnalysis::ROLES }, allow_nil: true
  validates :conversation_type, inclusion: { in: CallAnalysis::CONVERSATION_TYPES }, allow_nil: true
  validates :outcome_type, inclusion: { in: CallAnalysis::OUTCOME_TYPES }, allow_nil: true
  validates :intent_level, inclusion: { in: CallAnalysis::INTENT_LEVELS }, allow_nil: true
  validate :stage_scores_in_range

  private

  def stage_scores_in_range
    return errors.add(:stage_scores, 'must be an object') unless stage_scores.is_a?(Hash)

    invalid = stage_scores.reject { |_stage, score| score.nil? || (score.is_a?(Numeric) && score.between?(0, 100)) }
    errors.add(:stage_scores, "out of range: #{invalid.keys.join(', ')}") if invalid.any?
  end
end
