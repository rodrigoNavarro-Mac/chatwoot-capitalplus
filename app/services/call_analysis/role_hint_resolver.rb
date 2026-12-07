# Calcula una pista de rol determinística (no la decisión final — eso lo hace el LLM, ver
# StructuredAnalysisLlmService) aplicando la regla de negocio "setter hasta que la cita
# efectivamente sucede, asesor desde que ya se realizó" — no es interpretación de texto, es un
# hecho de calendario. Se basa en si el contacto ya tiene un CallAnalysis previo cuya cita
# (outcome_type: "cita") ya haya pasado antes de esta llamada. Si no hay ningún antecedente claro,
# no fuerza nada — nil deja que el LLM decida solo con el contenido de la llamada.
#
# ROL POR PERSONA (decisión de negocio 2026-12-07): si el agente tiene rol configurado en
# account.settings['call_analysis_agent_roles'] ({ "<user_id>" => "setter" | "asesor" }), ese rol es
# FIJO (#fixed_role) y gana sobre la regla temporal — un asesor confirmando una cita que aún no sucede
# se evalúa con el scorecard de asesor. La regla temporal solo aplica a agentes sin rol configurado.
class CallAnalysis::RoleHintResolver
  def initialize(call:)
    @call = call
  end

  def resolve
    return fixed_role if fixed_role
    return 'asesor' if previous_completed_appointment

    nil
  end

  def fixed_role
    return @fixed_role if defined?(@fixed_role)

    @fixed_role = configured_agent_role
  end

  private

  attr_reader :call

  def configured_agent_role
    roles = call.account.settings.to_h['call_analysis_agent_roles']
    return nil unless roles.is_a?(Hash) && call.accepted_by_agent_id

    roles[call.accepted_by_agent_id.to_s].presence_in(CallAnalysis::ROLES)
  end

  def previous_completed_appointment
    CallAnalysis.joins(:call)
                .where(account_id: call.account_id, calls: { contact_id: call.contact_id })
                .where(outcome_type: 'cita')
                .where('call_analyses.outcome_at <= ?', call.started_at || Time.current)
                .where.not(id: call.call_analysis&.id)
                .exists?
  end
end
