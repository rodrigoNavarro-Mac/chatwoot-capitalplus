# ¿A qué hora y qué día sí contesta la gente? Por cada intento de llamada saliente de Aircall cuenta
# si terminó en conversación real (CallAnalysis#conversation_status == 'real') o no (no contestó,
# buzón, filtro de llamadas, muy corta). Con eso el equipo decide cuándo concentrar las llamadas
# (2026-12-07: 6% de contacto a las 12h vs 38% a las 13h). Agregación pura en Ruby, sin LLM.
class V2::Reports::CallContactabilityBuilder
  TIMEZONE = 'America/Mexico_City'.freeze
  WEEKDAYS = %w[dom lun mar mie jue vie sab].freeze

  def initialize(account:, range:, agent_id: nil, inbox_id: nil)
    @account = account
    @range = range
    @agent_id = agent_id
    @inbox_id = inbox_id
  end

  def build
    rows = attempts
    {
      timezone: TIMEZONE,
      total_attempts: rows.size,
      total_conversations: rows.count { |row| row[:conversation] },
      by_hour: tally(rows) { |row| row[:time].hour },
      by_weekday: tally(rows) { |row| WEEKDAYS[row[:time].wday] }
    }
  end

  private

  attr_reader :account, :range, :agent_id, :inbox_id

  # Una fila por llamada saliente. Las contestadas sin analizar todavía no cuentan como conversación.
  def attempts
    scope = account.calls.aircall.outgoing.where(status: %w[completed no_answer], started_at: range)
    scope = scope.where(accepted_by_agent_id: agent_id) if agent_id.present?
    scope = scope.where(inbox_id: inbox_id) if inbox_id.present?
    real_ids = CallAnalysis.where(call_id: scope.select(:id), conversation_status: 'real').pluck(:call_id).to_set

    scope.pluck(:id, :started_at).map do |id, started_at|
      { time: started_at.in_time_zone(TIMEZONE), conversation: real_ids.include?(id) }
    end
  end

  def tally(rows, &key)
    rows.group_by(&key).sort_by { |k, _| key_order(k) }.map do |bucket, items|
      conversations = items.count { |row| row[:conversation] }
      { bucket: bucket, attempts: items.size, conversations: conversations, rate: (conversations * 100.0 / items.size).round(1) }
    end
  end

  def key_order(key)
    key.is_a?(Integer) ? key : WEEKDAYS.index(key)
  end
end
