# Seguimiento de leads nuevos sin llamada (ver CallAnalysis::PendingLeadCallsQuery). Corre cada hora
# (CallAnalysis::PendingLeadFollowupJob) y, solo de lunes a sábado en horario de oficina (CDMX):
#
# - Lista de la mañana: desde las 9:00, cada lead pendiente que llegó antes de las 9:00 de hoy (los de
#   la noche y los que se quedaron de ayer) recibe una tarea en Zoho que vence hoy.
# - Red de seguridad a las 24 h: si un lead cumple 24 h sin ninguna llamada, nota privada en la
#   conversación mencionando al asesor (le llega notificación) y tarea en Zoho si aún no tenía.
#
# Una sola tarea de Zoho y una sola nota por lead: las marcas van en
# conversation.additional_attributes['lead_call_followup'] con update_columns, para no disparar
# eventos ni mover la actividad de la conversación.
class CallAnalysis::PendingLeadFollowupService
  TIMEZONE = 'America/Mexico_City'.freeze
  MORNING_HOUR = 9
  CLOSING_HOUR = 19
  STALE_HOURS = 24
  FLAGS_KEY = 'lead_call_followup'.freeze

  def initialize(account:, now: Time.current)
    @account = account
    @now = now.in_time_zone(TIMEZONE)
  end

  def perform
    return unless working_hours?

    CallAnalysis::PendingLeadCallsQuery.new(account: account, now: now).leads.each do |lead|
      follow_up(lead)
    rescue StandardError => e
      ChatwootExceptionTracker.new(e, account: account).capture_exception
    end
  end

  private

  attr_reader :account, :now

  def working_hours?
    !now.sunday? && now.hour >= MORNING_HOUR && now.hour < CLOSING_HOUR
  end

  def follow_up(lead)
    flags = lead.conversation.additional_attributes.to_h[FLAGS_KEY].to_h
    stale = lead.age_hours(now) >= STALE_HOURS

    if stale && flags['alert_24h_at'].blank?
      create_private_note(lead)
      flags['alert_24h_at'] = now.iso8601
    end
    if flags['zoho_task_at'].blank? && (stale || lead.arrived_at < morning_cutoff)
      flags['zoho_task_at'] = now.iso8601 if create_zoho_task(lead)
    end
    save_flags(lead.conversation, flags)
  end

  def morning_cutoff
    now.change(hour: MORNING_HOUR)
  end

  def save_flags(conversation, flags)
    return if conversation.additional_attributes.to_h[FLAGS_KEY] == flags

    conversation.update_columns(additional_attributes: conversation.additional_attributes.to_h.merge(FLAGS_KEY => flags)) # rubocop:disable Rails/SkipsModelValidations
  end

  def create_private_note(lead)
    Messages::MessageBuilder.new(nil, lead.conversation, { content: note_content(lead), private: true }).perform
  end

  def note_content(lead, with_mention: true)
    owner = lead.conversation.assignee
    mention = with_mention && owner ? "[@#{owner.available_name}](mention://user/#{owner.id}/#{ERB::Util.url_encode(owner.available_name)}) " : ''
    ["⏰ #{mention}este lead llegó el #{arrived_label(lead)} y lleva #{lead.age_hours(now)} h sin ninguna llamada.",
     'Los leads que se llaman después de 24 h se contactan la mitad de veces (27% contra 47%). Márcale hoy.'].join("\n")
  end

  def create_zoho_task(lead)
    return false if zoho_hook.blank?

    zoho_id, zoho_module = zoho_target(lead.conversation.contact)
    return false if zoho_id.blank?

    Crm::Zoho::Api::TasksClient.new(zoho_hook).create(
      zoho_id: zoho_id, zoho_module: zoho_module,
      subject: "Llamar a lead nuevo: #{contact_label(lead)} (llegó #{arrived_label(lead)}, sin llamada)",
      details: { due_date: now.to_date, owner_email: lead.conversation.assignee&.email,
                 description: note_content(lead, with_mention: false) }
    )
    true
  end

  def zoho_hook
    return @zoho_hook if defined?(@zoho_hook)

    @zoho_hook = account.hooks.find_by(app_id: 'zoho_crm', status: 'enabled')
  end

  # El contacto lo crea la plantilla de Zoho sin guardar el zoho_id: se busca por teléfono (mismo
  # camino que Crm::Zoho::CallTaskSyncService), que además lo deja guardado en el contacto.
  def zoho_target(contact)
    ext = contact.additional_attributes.to_h['external'] || {}
    return [ext['zoho_deal_id'], 'Deals'] if ext['zoho_deal_id'].present?
    return [nil, nil] if zoho_hook.blank?

    result = Crm::Zoho::ContactFinderService.new(zoho_hook).find_or_create(contact)
    [result[:zoho_id], result[:zoho_module]]
  end

  def contact_label(lead)
    contact = lead.conversation.contact
    contact.name.presence || contact.phone_number
  end

  def arrived_label(lead)
    lead.arrived_at.in_time_zone(TIMEZONE).strftime('%d/%m %H:%M')
  end
end
