# Tarjeta "Leads por llamar" del reporte de Inteligencia de llamadas: leads nuevos de Zoho de las
# últimas 72 h que siguen sin ninguna llamada (ver CallAnalysis::PendingLeadCallsQuery). Es en vivo:
# un lead sale de la lista en cuanto se le llama.
class V2::Reports::PendingLeadCallsBuilder
  TIMEZONE = CallAnalysis::PendingLeadFollowupService::TIMEZONE
  FLAGS_KEY = CallAnalysis::PendingLeadFollowupService::FLAGS_KEY

  def initialize(account:, agent_id: nil, now: Time.current)
    @account = account
    @agent_id = agent_id.presence&.to_i
    @now = now
  end

  # [{ conversation_id:, contact_name:, phone_number:, assignee_name:, arrived_at:, age_hours:, overnight:,
  #    zoho_task_at:, alert_24h_at: }]
  def build
    leads = CallAnalysis::PendingLeadCallsQuery.new(account: account, now: now).leads
    leads = leads.select { |lead| lead.conversation.assignee_id == agent_id } if agent_id
    leads.map { |lead| row(lead) }
  end

  private

  attr_reader :account, :agent_id, :now

  def row(lead)
    conversation = lead.conversation
    flags = conversation.additional_attributes.to_h[FLAGS_KEY].to_h
    { conversation_id: conversation.display_id,
      contact_name: conversation.contact.name.presence || conversation.contact.phone_number,
      phone_number: conversation.contact.phone_number,
      assignee_name: conversation.assignee&.available_name,
      arrived_at: lead.arrived_at.to_i,
      age_hours: lead.age_hours(now),
      overnight: overnight?(lead.arrived_at),
      zoho_task_at: flags['zoho_task_at'],
      alert_24h_at: flags['alert_24h_at'] }
  end

  # Llegó fuera de horario (19:00–9:00 CDMX)
  def overnight?(time)
    hour = time.in_time_zone(TIMEZONE).hour
    hour >= CallAnalysis::PendingLeadFollowupService::CLOSING_HOUR || hour < CallAnalysis::PendingLeadFollowupService::MORNING_HOUR
  end
end
