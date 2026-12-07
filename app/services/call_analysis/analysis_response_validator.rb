# Valida la respuesta del LLM de análisis (CallAnalysis::StructuredAnalysisLlmService) antes de
# guardarla. Bloquea solo si falta la clasificación mínima (rol/tipo/resultado/confianza) o si un
# valor está fuera del vocabulario cerrado — esto último antes tronaba al guardar (validación del
# modelo) en vez de quedar como error limpio y reintentable (CA#2417, 2026-12-07). Una objeción o un
# riesgo individual mal etiquetado no invalida todo: lo descarta el servicio.
module CallAnalysis::AnalysisResponseValidator
  class InvalidClassificationError < StandardError; end

  REQUIRED = %w[role conversation_type confidence outcome_type].freeze
  VOCABULARIES = {
    'role' => CallAnalysis::ROLES, 'conversation_type' => CallAnalysis::CONVERSATION_TYPES,
    'outcome_type' => CallAnalysis::OUTCOME_TYPES, 'confidence' => CallAnalysis::CONFIDENCE_LEVELS,
    'intent_level' => CallAnalysis::INTENT_LEVELS
  }.freeze

  def self.validate!(parsed)
    missing = REQUIRED.select { |key| parsed[key].blank? }
    raise InvalidClassificationError, "faltan claves: #{missing.join(', ')}" if missing.any?

    invalid = VOCABULARIES.select { |key, allowed| parsed[key].present? && allowed.exclude?(parsed[key]) }
    raise InvalidClassificationError, "valores inválidos: #{invalid.keys.map { |k| "#{k}=#{parsed[k]}" }.join(', ')}" if invalid.any?
  end
end
