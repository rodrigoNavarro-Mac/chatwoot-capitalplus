# Guarda en `conversation.custom_attributes` los datos del lead que capturan los bots (nombre,
# razon_compra, plazo, horario_visita, horario_llamada). Esas llaves las leen el push a Zoho
# (ZohoCrmController), las cadencias (RazonCompraResolver) y Revenue Intelligence, así que el bot de
# flujos y Captain deben escribir exactamente las mismas.
class AgentBots::LeadCaptureService
  LEAD_NOTE_HEADER = '📋 *Datos del lead (capturado por bot):*'.freeze

  def self.sync_contact_name(contact, nombre)
    return if nombre.blank? || contact.blank? || contact.name == nombre

    contact.update!(name: nombre)
    Rails.logger.info("[LeadCapture] contact ##{contact.id} name → #{nombre.inspect}")
  rescue StandardError => e
    Rails.logger.error("[LeadCapture] contact name update failed: #{e.message}")
  end

  # sender: el AgentBot o el Captain::Assistant que firma la nota privada.
  def initialize(conversation, sender:)
    @conversation = conversation
    @sender = sender
  end

  # Guarda varios atributos de una vez (los vacíos se ignoran). Devuelve las llaves guardadas.
  def capture(attributes)
    values = attributes.to_h.transform_keys(&:to_s).compact_blank
    return [] if values.empty?

    @conversation.update!(custom_attributes: @conversation.custom_attributes.merge(values))
    self.class.sync_contact_name(@conversation.contact, values['nombre']) if values.key?('nombre')
    values.keys
  end

  def post_lead_note
    attrs = @conversation.reload.custom_attributes
    content = "#{LEAD_NOTE_HEADER}\n• Nombre: #{attrs['nombre'].presence || '—'}\n" \
              "• Razón de compra: #{attrs['razon_compra'].presence || '—'}\n• Plazo de decisión: #{attrs['plazo'].presence || '—'}"
    @conversation.messages.create!(
      account_id: @conversation.account_id, inbox_id: @conversation.inbox_id,
      message_type: :outgoing, private: true, content: content, sender: @sender
    )
  rescue StandardError => e
    Rails.logger.error("[LeadCapture] post_lead_note failed: #{e.message}")
  end
end
