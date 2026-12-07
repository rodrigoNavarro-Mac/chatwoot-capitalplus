# Leads nuevos de Zoho que todavía no tienen ninguna llamada de Aircall desde que llegaron.
#
# "Lead nuevo" = conversación cuyo primer mensaje es la plantilla automática que manda Zoho al llegar el
# lead (Crm::Zoho::SendInitialTemplateService: outgoing, sin sender, con template_params). Cualquier
# llamada al contacto desde ese momento (saliente o entrante) lo saca de la lista.
#
# Medido en prod 2026-12-07 (90 días, 529 leads): llamar en 15 min o al día siguiente da lo mismo
# (~47% contactado en 3 días), pero pasar de 24 h sin llamada lo baja a 27%, y 25 nunca se llamaron.
class CallAnalysis::PendingLeadCallsQuery
  LOOKBACK = 72.hours
  # Holgura: la llamada puede registrarse segundos antes que el mensaje de la plantilla.
  CALL_TOLERANCE = 5.minutes

  Lead = Struct.new(:conversation, :arrived_at, keyword_init: true) do
    def age_hours(now = Time.current)
      ((now - arrived_at) / 1.hour).floor
    end
  end

  def initialize(account:, now: Time.current, lookback: LOOKBACK)
    @account = account
    @now = now
    @lookback = lookback
  end

  # [Lead] del más viejo al más nuevo
  def leads
    new_lead_arrivals.filter_map do |conversation_id, arrived_at|
      conversation = conversations[conversation_id]
      next unless open_lead?(conversation)
      next if called_since?(conversation.contact_id, arrived_at)

      Lead.new(conversation: conversation, arrived_at: arrived_at)
    end.sort_by(&:arrived_at)
  end

  private

  attr_reader :account, :now, :lookback

  def new_lead_arrivals
    @new_lead_arrivals ||= begin
      firsts = first_template_at
      first_message_at = Message.where(conversation_id: firsts.keys).reorder(nil).group(:conversation_id).minimum(:created_at)
      firsts.select { |conversation_id, at| first_message_at[conversation_id].to_i >= (at - 1.minute).to_i }
    end
  end

  def first_template_at
    Message.where(account_id: account.id, message_type: :outgoing, sender_id: nil, created_at: (now - lookback)..now)
           .where("messages.additional_attributes::jsonb -> 'template_params' IS NOT NULL")
           .reorder(nil).group(:conversation_id).minimum(:created_at)
  end

  def conversations
    @conversations ||= Conversation.where(id: new_lead_arrivals.keys).includes(:contact, :assignee).index_by(&:id)
  end

  def open_lead?(conversation)
    conversation.present? && !conversation.resolved? && conversation.contact.present? && !conversation.contact.blocked?
  end

  def called_since?(contact_id, arrived_at)
    last_call = last_call_by_contact[contact_id]
    last_call.present? && last_call >= arrived_at - CALL_TOLERANCE
  end

  def last_call_by_contact
    @last_call_by_contact ||= Call.where(account_id: account.id, contact_id: conversations.values.map(&:contact_id))
                                  .where('created_at >= ?', now - lookback - CALL_TOLERANCE)
                                  .group(:contact_id).maximum(:created_at)
  end
end
