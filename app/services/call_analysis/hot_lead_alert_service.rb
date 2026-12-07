# Avisa cuando una llamada muestra intención ALTA pero termina sin cita — los leads más valiosos y
# hoy nadie los veía hasta abrir el reporte (2026-12-07: 4 en 4 días). Deja:
# - una nota privada en la conversación que menciona al agente asignado (le llega notificación), y
# - una tarea en Zoho para hoy, en el Deal/Lead del contacto.
#
# Solo para llamadas recientes (FRESH_WINDOW): un reanálisis o backfill de llamadas viejas nunca debe
# meter mensajes nuevos en conversaciones viejas. Idempotente: marca evidence['hot_lead_alert_at'].
class CallAnalysis::HotLeadAlertService
  FRESH_WINDOW = 24.hours

  def initialize(analysis)
    @analysis = analysis
    @call = analysis.call
    @conversation = analysis.call.conversation
  end

  def self.applies?(analysis)
    analysis.completed? && analysis.conversation_status == 'real' && analysis.intent_level == 'alta' &&
      analysis.outcome_type != 'cita' && analysis.evidence.to_h['hot_lead_alert_at'].blank? &&
      (analysis.call.started_at || analysis.call.created_at) > FRESH_WINDOW.ago
  end

  def perform
    return unless self.class.applies?(analysis)

    analysis.update!(evidence: analysis.evidence.to_h.merge('hot_lead_alert_at' => Time.current.iso8601))
    create_private_note
    create_zoho_task
  end

  private

  attr_reader :analysis, :call, :conversation

  def owner
    conversation.assignee || analysis.agent
  end

  def create_private_note
    Messages::MessageBuilder.new(nil, conversation, { content: note_content, private: true }).perform
  end

  def note_content
    lines = ["🔥 #{mention}lead con intención ALTA y sin cita en la llamada del #{call_time}.",
             "Resultado: #{analysis.outcome_type.to_s.humanize}."]
    signals = Array(analysis.evidence.to_h['intent_signals']).first(3)
    lines << "Señales: #{signals.join('; ')}." if signals.any?
    quote = analysis.evidence.to_h['outcome_evidence']
    lines << "Cita: “#{quote}”" if quote.present?
    lines << 'Siguiente paso sugerido: volver a llamar hoy y proponer día y hora concretos para la visita.'
    lines.join("\n")
  end

  def mention
    return '' if owner.blank?

    "[@#{owner.available_name}](mention://user/#{owner.id}/#{ERB::Util.url_encode(owner.available_name)}) "
  end

  def call_time
    (call.started_at || call.created_at).in_time_zone('America/Mexico_City').strftime('%d/%m %H:%M')
  end

  def create_zoho_task
    hook = analysis.account.hooks.find_by(app_id: 'zoho_crm', status: 'enabled')
    zoho_id, zoho_module = zoho_target
    return if hook.blank? || zoho_id.blank?

    Crm::Zoho::Api::TasksClient.new(hook).create(
      zoho_id: zoho_id, zoho_module: zoho_module,
      subject: "Lead caliente sin cita — proponer fecha de visita (llamada #{call_time})",
      details: { due_date: Date.current, owner_email: owner&.email, description: note_content.gsub(%r{\[@([^\]]+)\]\(mention://[^)]+\)}, '@\1') }
    )
  rescue StandardError => e
    ChatwootExceptionTracker.new(e, account: analysis.account).capture_exception
  end

  def zoho_target
    ext = call.contact&.additional_attributes.to_h['external'] || {}
    return [ext['zoho_deal_id'], 'Deals'] if ext['zoho_deal_id'].present?

    [ext['zoho_id'], ext['zoho_module']]
  end
end
