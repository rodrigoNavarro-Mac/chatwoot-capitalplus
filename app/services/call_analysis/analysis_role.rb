# Rol con el que se analiza una llamada: la pista (hint) que el LLM puede confirmar o contradecir,
# y el rol FIJO por persona (agente con rol configurado, ver CallAnalysis::RoleHintResolver), que el
# LLM no puede cambiar. Normaliza la respuesta del modelo antes de validarla.
class CallAnalysis::AnalysisRole
  attr_reader :hint, :fixed

  def initialize(hint:, fixed: nil)
    @hint = hint.presence_in(CallAnalysis::ROLES)
    @fixed = fixed.presence_in(CallAnalysis::ROLES)
  end

  # Línea para el prompt del usuario.
  def prompt_line
    if fixed
      stages = CallAnalysis::ScorecardConfig.stage_keys(fixed).join(', ')
      return "ROL FIJO: #{fixed} (rol del agente que llama; etapas: #{stages})"
    end

    "role_hint: #{hint || 'sin señal clara — decide con la evidencia de la llamada'}"
  end

  def apply!(parsed)
    fill_missing!(parsed)
    force_fixed!(parsed)
  end

  private

  # En prod (2026-12-03) el modelo a veces dejaba "role" vacío y eso tiraba el análisis entero.
  def fill_missing!(parsed)
    return if parsed['role'].present?

    parsed['role'] = hint || 'setter'
    parsed['role_confidence_note'] = "Rol no indicado por el modelo; se usó #{hint ? 'la pista de rol' : 'setter por defecto'}."
  end

  def force_fixed!(parsed)
    return if fixed.blank? || parsed['role'] == fixed

    parsed['role_confidence_note'] = "Rol fijo por persona (#{fixed}); el modelo sugería #{parsed['role']}."
    parsed['role'] = fixed
  end
end
